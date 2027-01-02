import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

actor ConversationSynchronizer {
    
    static let systemUserID = "00000000-0000-0000-0000-000000000000"
    
    private struct ConversationRefreshResult: Sendable {
        let conversation: Conversation
        let waitForProfiles: (@Sendable () async throws -> Void)?
    }
    
    private static let backgroundRefreshRetryPolicy = ManagedTaskQueue.RetryPolicy(
        maxAttempts: 3,
        shouldRetry: { error in
            !MessagingEngineError.isLifecycleInterruption(error)
                && !MessagingEngineError.isPermanentHTTPRejection(error)
        },
    )
    
    private let taskKeyPrefix = "messaging-sync:\(UUID().uuidString):"
    private let account: MessagingAccountContext
    private let process: ProcessProfile
    private let userStore: UserStore
    private let httpClient: HTTPClient
    private let managedTasks: ManagedTaskQueue
    private let eventBus: MessagingEventBus
    private let logger: MixinLogger
    
    private var isIncomingRecoveryEnabled = false
    private var needsRecoveryScan = false
    private var recoveryTask: Task<Void, Never>?
    
    init(
        account: MessagingAccountContext,
        process: ProcessProfile,
        userStore: UserStore,
        httpClient: HTTPClient,
        managedTasks: ManagedTaskQueue,
        eventBus: MessagingEventBus,
        logger: MixinLogger,
    ) {
        self.account = account
        self.process = process
        self.userStore = userStore
        self.httpClient = httpClient
        self.managedTasks = managedTasks
        self.eventBus = eventBus
        self.logger = logger
    }
    
    func finishSessionTasks() async {
        await managedTasks.cancelAndWait(keysWithPrefix: taskKeyPrefix)
    }
    
    func startIncomingRecovery() {
        isIncomingRecoveryEnabled = true
        scheduleRecoveryScan()
    }
    
    func stopIncomingRecovery() async {
        isIncomingRecoveryEnabled = false
        let task = recoveryTask
        task?.cancel()
        await task?.value
    }
    
    private func scheduleRecoveryScan() {
        guard isIncomingRecoveryEnabled else {
            return
        }
        needsRecoveryScan = true
        guard recoveryTask == nil else {
            return
        }
        recoveryTask = Task(priority: .utility) {
            defer { recoveryTask = nil }
            var delay = Duration.seconds(1)
            while !Task.isCancelled {
                needsRecoveryScan = false
                do {
                    let ids = try await userStore.conversations.pendingIncomingSyncIDs()
                    let userIDs = try await userStore.users.pendingSyncIDs()
                    if ids.isEmpty && userIDs.isEmpty && !needsRecoveryScan {
                        return
                    }
                    var hasTransientFailure = false
                    for id in ids {
                        try Task.checkCancellation()
                        do {
                            guard id != account.userID, id != Self.systemUserID, !id.isEmpty,
                                  let conversation = try await userStore.conversations.fetch(id: id)
                            else {
                                try await userStore.conversations.setIncomingSyncPending(false, conversationID: id)
                                continue
                            }
                            if conversation.status == ConversationStatus.start.rawValue,
                               let category = conversation.category, !category.isEmpty
                            {
                                _ = try await createConversation(conversation, fallbackRecipientID: nil)
                            } else {
                                _ = try await syncConversation(conversationID: id, onlyIfPending: true)
                            }
                        } catch {
                            if MessagingEngineError.isLifecycleInterruption(error) {
                                return
                            }
                            if MessagingEngineError.isPermanentHTTPRejection(error) {
                                try await userStore.conversations.setIncomingSyncPending(false, conversationID: id)
                            } else {
                                hasTransientFailure = true
                            }
                        }
                    }
                    for id in userIDs {
                        try Task.checkCancellation()
                        do {
                            try await syncUsersIfNeeded(ids: [id])
                            try await userStore.users.setSyncPending(false, ids: [id])
                        } catch {
                            if MessagingEngineError.isLifecycleInterruption(error) {
                                return
                            }
                            if MessagingEngineError.isPermanentHTTPRejection(error) {
                                try await userStore.users.setSyncPending(false, ids: [id])
                            } else {
                                hasTransientFailure = true
                            }
                        }
                    }
                    if !hasTransientFailure {
                        delay = .seconds(1)
                        continue
                    }
                } catch {
                    if MessagingEngineError.isLifecycleInterruption(error) {
                        return
                    }
                    logger.warning(
                        category: "ConversationSynchronizer",
                        message: "Cannot drain pending conversation syncs",
                        metadata: ["error": "\(error)"],
                    )
                }
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
                delay = min(delay * 2, .seconds(60))
            }
        }
    }
    
    func ensureConversationExistsForIncoming(
        conversationID: String,
        senderID: String,
        createdAt: String,
        isRejoining: Bool,
    ) async throws -> Conversation? {
        if let existing = try await userStore.conversations.fetch(id: conversationID) {
            // Same as Android: messages that arrive late don't refresh a group the user has left. Only joining
            // it again does. A placeholder rejected by the server has no category yet, so keep trying it.
            let hasLeft = existing.status == ConversationStatus.quit.rawValue && existing.category?.isEmpty == false
            if hasLeft && !isRejoining {
                return existing
            }
            if existing.status == ConversationStatus.success.rawValue
                || (existing.status == ConversationStatus.start.rawValue && existing.category == ConversationCategory.group.rawValue)
            {
                return existing
            }
        }
        try await userStore.conversations.insertPlaceholderIfAbsent(
            conversationID: conversationID,
            ownerID: senderID,
            createdAt: createdAt,
        )
        do {
            return try await syncConversation(conversationID: conversationID)
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw error
            }
            if !MessagingEngineError.isPermanentHTTPRejection(error) {
                try await userStore.conversations.setIncomingSyncPending(true, conversationID: conversationID)
                scheduleRecoveryScan()
            }
            logger.warning(
                category: "ConversationSynchronizer",
                message: "Incoming conversation sync failed; continuing with placeholder",
                metadata: [
                    "conversationID": conversationID,
                    "error": "\(error)",
                ],
            )
            return try await userStore.conversations.fetch(id: conversationID)
        }
    }
    
    func ensureConversationReadyForSending(
        conversationID: String,
        fallbackRecipientID: String?,
    ) async throws -> Conversation {
        if let existing = try await userStore.conversations.fetch(id: conversationID) {
            if existing.status == ConversationStatus.quit.rawValue {
                throw MessagingEngineError.invalidConversation(conversationID)
            }
            if existing.status == ConversationStatus.success.rawValue {
                return existing
            }
            if existing.status == ConversationStatus.start.rawValue {
                if existing.category?.isEmpty != false {
                    let synced = try await syncConversation(conversationID: conversationID)
                    if synced.status == ConversationStatus.quit.rawValue {
                        throw MessagingEngineError.invalidConversation(conversationID)
                    }
                    return synced
                }
                return try await createConversation(existing, fallbackRecipientID: fallbackRecipientID)
            }
            return existing
        }
        guard let fallbackRecipientID, !fallbackRecipientID.isEmpty else {
            throw MessagingEngineError.invalidConversation(conversationID)
        }
        let placeholder = Conversation(
            conversationID: conversationID,
            ownerID: fallbackRecipientID,
            category: ConversationCategory.contact.rawValue,
            name: nil,
            iconURL: nil,
            announcement: nil,
            lastMessageID: nil,
            lastMessageCreatedAt: nil,
            lastReadMessageID: nil,
            unseenMessageCount: 0,
            status: ConversationStatus.start.rawValue,
            draft: nil,
            muteUntil: nil,
            codeURL: nil,
            pinTime: nil,
            expireIn: 0,
            createdAt: Date().rfc3339String(),
        )
        try await userStore.conversations.save(placeholder)
        return try await createConversation(placeholder, fallbackRecipientID: fallbackRecipientID)
    }
    
    @discardableResult
    func syncConversation(conversationID: String) async throws -> Conversation {
        try await syncConversation(conversationID: conversationID, onlyIfPending: false)
    }
    
    // FIXME: Legacy system updates schedule conversation, user and circle refreshes in memory.
    // If the process exits after history and the ACK job commit, the refresh can be lost.
    // To recover it, upsert an intent keyed by object type and ID in that same transaction.
    // Clear only the processed version so updates received during a refresh remain pending.
    func scheduleRefreshConversation(conversationID: String) async {
        guard !conversationID.isEmpty else {
            return
        }
        _ = try? await enqueueConversationRefresh(conversationID: conversationID, onlyIfPending: false)
    }
    
    func scheduleRefreshUsers(ids userIDs: [String]) async {
        let filtered = Array(
            Set(
                userIDs.filter { !$0.isEmpty && $0 != Self.systemUserID },
            ),
        ).sorted()
        guard !filtered.isEmpty else {
            return
        }
        let key = "\(taskKeyPrefix)refresh-users:\(filtered.joined(separator: ","))"
        let logger = self.logger
        _ = await managedTasks.enqueue(
            key: key,
            priority: .medium,
            retryPolicy: Self.backgroundRefreshRetryPolicy,
        ) { [weak self] in
            guard let self else {
                return
            }
            do {
                try await self.refreshUsers(ids: filtered)
            } catch {
                if !MessagingEngineError.isLifecycleInterruption(error) {
                    logger.warning(
                        category: "ConversationSynchronizer",
                        message: "Background user refresh failed",
                        metadata: [
                            "userIDs": filtered.joined(separator: ","),
                            "error": "\(error)",
                        ],
                    )
                }
                throw error
            }
        }
    }
    
    func refreshUsers(ids userIDs: [String]) async throws {
        try Task.checkCancellation()
        let filtered = Array(
            Set(
                userIDs.filter { !$0.isEmpty && $0 != Self.systemUserID },
            ),
        ).sorted()
        guard !filtered.isEmpty else {
            return
        }
        let responses = try await httpClient.fetchUsers(ids: filtered)
        try Task.checkCancellation()
        try await userStore.users.upsertProfiles(responses)
    }
    
    func syncUserForParticipant(userID: String) async throws -> ParticipantStatus {
        guard !userID.isEmpty else {
            return .error
        }
        if userID == Self.systemUserID || userID == account.userID {
            return .success
        }
        if try await userStore.users.fetchMissingUserIDs(among: [userID]).isEmpty {
            return .success
        }
        do {
            try Task.checkCancellation()
            let response = try await httpClient.users(id: userID)
            try Task.checkCancellation()
            try await userStore.users.upsertProfiles([response])
            return .success
        } catch HTTPClient.HTTPClientError.response(.notFound) {
            return .error
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw error
            }
            if !MessagingEngineError.isPermanentHTTPRejection(error) {
                try await userStore.users.setSyncPending(true, ids: [userID])
                scheduleRecoveryScan()
            }
            return .start
        }
    }
    
    func scheduleRefreshCircle(circleID: String) async {
        guard !circleID.isEmpty else {
            return
        }
        let key = "\(taskKeyPrefix)refresh-circle:\(circleID)"
        let logger = self.logger
        _ = await managedTasks.enqueue(
            key: key,
            priority: .medium,
            retryPolicy: Self.backgroundRefreshRetryPolicy,
        ) { [weak self] in
            guard let self else {
                return
            }
            do {
                try await self.refreshCircle(circleID: circleID)
            } catch {
                if !MessagingEngineError.isLifecycleInterruption(error) {
                    logger.warning(
                        category: "ConversationSynchronizer",
                        message: "Background circle refresh failed",
                        metadata: [
                            "circleID": circleID,
                            "error": "\(error)",
                        ],
                    )
                }
                throw error
            }
        }
    }
    
    func refreshCircle(circleID: String) async throws {
        try Task.checkCancellation()
        guard !circleID.isEmpty else {
            return
        }
        let response = try await httpClient.circles(id: circleID)
        try Task.checkCancellation()
        let circle = Circle(
            circleID: response.circleID,
            name: response.name,
            createdAt: response.createdAt,
        )
        try await userStore.circles.save(circle)
        await eventBus.emit(.circleUpdated(circleID: circle.circleID))
    }
    
    func fetchUserSessions(userIDs: [String]) async throws -> [UserSessionResponse] {
        try await httpClient.fetchSignalSessions(userIDs: userIDs)
    }
    
    func syncAppIfNeeded(
        appID: String,
        cardUpdatedAt: String?,
    ) async throws {
        guard !appID.isEmpty else {
            return
        }
        let hasApp = try await userStore.apps.exists(id: appID)
        if hasApp {
            let existingUpdatedAt = try await userStore.apps.fetchUpdatedAt(appID: appID)
            if existingUpdatedAt == cardUpdatedAt {
                return
            }
        }
        do {
            try Task.checkCancellation()
            let response = try await httpClient.users(id: appID)
            try Task.checkCancellation()
            try await userStore.users.upsertProfiles([response])
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw error
            }
            logger.warning(
                category: "ConversationSynchronizer",
                message: "App card metadata sync failed",
                metadata: [
                    "appID": appID,
                    "error": "\(error)",
                ],
            )
            if !MessagingEngineError.isPermanentHTTPRejection(error) {
                await scheduleRefreshUsers(ids: [appID])
            }
        }
    }
    
    func syncStickerIfNeeded(stickerID: String) async throws -> Bool {
        guard !stickerID.isEmpty else {
            return false
        }
        if try await userStore.stickers.stickerExists(id: stickerID) {
            return true
        }
        do {
            try await fetchAndSaveSticker(stickerID: stickerID)
            return true
        } catch HTTPClient.HTTPClientError.response(.notFound) {
            return false
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw error
            }
            logger.warning(
                category: "ConversationSynchronizer",
                message: "Sticker sync failed; proceeding with message",
                metadata: [
                    "stickerID": stickerID,
                    "error": "\(error)",
                ],
            )
            if !MessagingEngineError.isPermanentHTTPRejection(error) {
                await scheduleRefreshSticker(stickerID: stickerID)
            }
            return true
        }
    }
    
    func scheduleRefreshSticker(stickerID: String) async {
        guard !stickerID.isEmpty else {
            return
        }
        let key = "\(taskKeyPrefix)refresh-sticker:\(stickerID)"
        let logger = self.logger
        _ = await managedTasks.enqueue(
            key: key,
            priority: .medium,
            retryPolicy: Self.backgroundRefreshRetryPolicy,
        ) { [weak self] in
            guard let self else {
                return
            }
            do {
                try await self.fetchAndSaveSticker(stickerID: stickerID)
            } catch {
                if !MessagingEngineError.isLifecycleInterruption(error) {
                    logger.warning(
                        category: "ConversationSynchronizer",
                        message: "Background sticker refresh failed",
                        metadata: [
                            "stickerID": stickerID,
                            "error": "\(error)",
                        ],
                    )
                }
                throw error
            }
        }
    }
    
    func syncContactUserIfNeeded(userID: String) async throws -> Bool {
        guard !userID.isEmpty else {
            return false
        }
        if userID == Self.systemUserID || userID == account.userID {
            return true
        }
        if try await userStore.users.userExists(id: userID) {
            return true
        }
        do {
            try Task.checkCancellation()
            let response = try await httpClient.users(id: userID)
            try Task.checkCancellation()
            try await userStore.users.upsertProfiles([response])
            return true
        } catch HTTPClient.HTTPClientError.response(.notFound) {
            return false
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw error
            }
            logger.warning(
                category: "ConversationSynchronizer",
                message: "Shared contact user sync failed; proceeding with message",
                metadata: [
                    "userID": userID,
                    "error": "\(error)",
                ],
            )
            if !MessagingEngineError.isPermanentHTTPRejection(error) {
                try await userStore.users.setSyncPending(true, ids: [userID])
                scheduleRecoveryScan()
            }
            return true
        }
    }
    
    func syncSafeAssetAndChainIfNeeded(assetID: String) async throws {
        guard !assetID.isEmpty else {
            return
        }
        var chainID = try await userStore.tokens.fetchChainID(assetID: assetID)
        if chainID == nil {
            do {
                try Task.checkCancellation()
                let response = try await httpClient.safeAssets(id: assetID)
                try Task.checkCancellation()
                let token = MixinToken(
                    assetID: response.assetID,
                    kernelAssetID: response.kernelAssetID,
                    symbol: response.displaySymbol,
                    name: response.displayName,
                    iconURL: response.iconURL,
                    btcPrice: response.btcPrice,
                    usdPrice: response.usdPrice,
                    chainID: response.chainID,
                    usdChange: response.usdChange,
                    btcChange: response.btcChange,
                    dust: response.dust,
                    confirmations: response.confirmations,
                    assetKey: response.assetKey,
                    precision: response.precision,
                    collectionHash: response.collectionHash,
                    primitiveAssetID: response.primitiveAssetID,
                )
                try await userStore.tokens.save(token)
                chainID = token.chainID
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    throw error
                }
                logger.warning(
                    category: "ConversationSynchronizer",
                    message: "Safe asset sync failed",
                    metadata: [
                        "assetID": assetID,
                        "error": "\(error)",
                    ],
                )
            }
        }
        if let chainID, !chainID.isEmpty, !(try await userStore.chains.chainExists(id: chainID)) {
            do {
                try Task.checkCancellation()
                let response = try await httpClient.networkChains(id: chainID)
                try Task.checkCancellation()
                let chain = Chain(
                    chainID: response.chainID,
                    name: response.name,
                    symbol: response.symbol,
                    iconURL: response.iconURL,
                    threshold: response.threshold,
                    withdrawalMemoPossibility: response.withdrawalMemoPossibility,
                )
                try await userStore.chains.save(chain)
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    throw error
                }
                logger.warning(
                    category: "ConversationSynchronizer",
                    message: "Chain sync failed",
                    metadata: [
                        "chainID": chainID,
                        "error": "\(error)",
                    ],
                )
            }
        }
    }
    
    /// The message shows the name and icon of the asset, and can't be opened without it.
    func syncLegacyAssetIfNeeded(assetID: String) async throws {
        guard !assetID.isEmpty, try await userStore.legacyAssetItem(id: assetID) == nil else {
            return
        }
        do {
            try Task.checkCancellation()
            let asset: Asset = try await httpClient.legacyAsset(id: assetID)
            try Task.checkCancellation()
            try await userStore.saveLegacyAssets([asset])
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw error
            }
            logger.warning(
                category: "ConversationSynchronizer",
                message: "Legacy asset sync failed",
                metadata: [
                    "assetID": assetID,
                    "error": "\(error)",
                ],
            )
        }
    }
    
    func fetchAndSaveInscription(
        inscriptionHash: String,
    ) async throws -> InscriptionMessageContent {
        try Task.checkCancellation()
        let response = try await httpClient.safeInscriptionItems(hash: inscriptionHash)
        try Task.checkCancellation()
        let inscription = Inscription(
            inscriptionHash: response.inscriptionHash,
            collectionHash: response.collectionHash,
            sequence: response.sequence,
            contentType: response.contentType,
            contentURL: response.contentURL,
            occupiedBy: response.occupiedBy,
            occupiedAt: response.occupiedAt,
            createdAt: response.createdAt,
            updatedAt: response.updatedAt,
            traits: response.traits,
            owner: response.owner,
        )
        try await userStore.inscriptions.save(inscription: inscription)
        
        let collection: InscriptionCollection
        if let cached = try await userStore.inscriptions.fetchCollection(hash: inscription.collectionHash) {
            collection = cached
        } else {
            try Task.checkCancellation()
            let collectionResponse = try await httpClient.safeInscriptionCollections(
                hash: inscription.collectionHash,
            )
            try Task.checkCancellation()
            let fetched = InscriptionCollection(
                collectionHash: collectionResponse.collectionHash,
                supply: collectionResponse.supply,
                unit: collectionResponse.unit,
                symbol: collectionResponse.symbol,
                name: collectionResponse.name,
                iconURL: collectionResponse.iconURL,
                createdAt: collectionResponse.createdAt,
                updatedAt: collectionResponse.updatedAt,
                description: collectionResponse.description,
            )
            try await userStore.inscriptions.save(collection: fetched)
            collection = fetched
        }
        return InscriptionMessageContent(
            collection: collection,
            inscription: inscription,
        )
    }
    
    func scheduleRefreshInscription(
        inscriptionHash: String,
        messageID: String?,
        snapshotID: String?,
    ) async {
        guard !inscriptionHash.isEmpty else {
            return
        }
        let key = "\(taskKeyPrefix)refresh-inscription:\(inscriptionHash)"
        let logger = self.logger
        _ = await managedTasks.enqueue(
            key: key,
            priority: .medium,
            retryPolicy: Self.backgroundRefreshRetryPolicy,
        ) { [weak self] in
            guard let self else {
                return
            }
            do {
                let item: InscriptionMessageContent
                if let inscription = try await self.userStore.inscriptions.fetchInscription(hash: inscriptionHash),
                   let collection = try await self.userStore.inscriptions.fetchCollection(hash: inscription.collectionHash)
                {
                    item = InscriptionMessageContent(
                        collection: collection,
                        inscription: inscription,
                    )
                } else {
                    item = try await self.fetchAndSaveInscription(inscriptionHash: inscriptionHash)
                }
                if let messageID, let content = item.encodedMessageContent() {
                    try await self.userStore.messages.updateContent(id: messageID, content: content)
                }
                await self.eventBus.emit(
                    .inscriptionSynced(
                        inscriptionHash: inscriptionHash,
                        messageID: messageID,
                        snapshotID: snapshotID,
                    ),
                )
            } catch {
                if !MessagingEngineError.isLifecycleInterruption(error) {
                    logger.warning(
                        category: "ConversationSynchronizer",
                        message: "Background inscription refresh failed",
                        metadata: [
                            "inscriptionHash": inscriptionHash,
                            "error": "\(error)",
                        ],
                    )
                }
                throw error
            }
        }
    }
    
    private func fetchAndSaveSticker(stickerID: String) async throws {
        try Task.checkCancellation()
        let response = try await httpClient.stickers(id: stickerID)
        try Task.checkCancellation()
        let sticker = Sticker(
            stickerID: response.stickerID,
            name: response.name,
            assetURL: response.assetURL,
            assetType: response.assetType,
            assetWidth: response.assetWidth,
            assetHeight: response.assetHeight,
            lastUseAt: nil,
            albumID: response.albumID,
        )
        try await userStore.stickers.upsertPreservingLastUseAt(sticker)
        await eventBus.emit(.stickerSynced(stickerID: sticker.stickerID))
    }
    
    private func enqueueConversationRefresh(
        conversationID: String,
        onlyIfPending: Bool,
    ) async throws -> @Sendable () async throws -> ConversationRefreshResult {
        // A refresh limited to pending conversations may discard its response, so others must not join it.
        let keyName = onlyIfPending ? "pending-conversation" : "conversation"
        return try await managedTasks.enqueueOrJoin(
            key: "\(taskKeyPrefix)\(keyName):\(conversationID)",
            priority: .medium,
            retryPolicy: process.isAppExtension ? .none : Self.backgroundRefreshRetryPolicy,
        ) {
            do {
                return try await self.refreshConversation(conversationID: conversationID, onlyIfPending: onlyIfPending)
            } catch {
                if !MessagingEngineError.isLifecycleInterruption(error) {
                    self.logger.warning(
                        category: "ConversationSynchronizer",
                        message: "Conversation refresh failed",
                        metadata: ["conversationID": conversationID, "error": "\(error)"],
                    )
                }
                throw error
            }
        }
    }
    
    private func syncConversation(conversationID: String, onlyIfPending: Bool) async throws -> Conversation {
        try Task.checkCancellation()
        let waitForConversation = try await enqueueConversationRefresh(
            conversationID: conversationID,
            onlyIfPending: onlyIfPending,
        )
        let result = try await waitForConversation()
        try Task.checkCancellation()
        do {
            try await result.waitForProfiles?()
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw error
            }
        }
        return result.conversation
    }
    
    private func refreshConversation(conversationID: String, onlyIfPending: Bool) async throws -> ConversationRefreshResult {
        try Task.checkCancellation()
        let response: ConversationResponse
        do {
            response = try await httpClient.conversations(id: conversationID)
        } catch {
            if case let HTTPClient.HTTPClientError.response(rejection) = error, rejection == .forbidden || rejection == .notFound {
                try await userStore.conversations.quitRejectedPlaceholder(
                    conversationID: conversationID,
                    accountUserID: account.userID,
                )
            }
            throw error
        }
        try Task.checkCancellation()
        return try await applyConversation(response, onlyIfPending: onlyIfPending)
    }
    
    func saveConversation(_ response: ConversationResponse) async throws {
        try Task.checkCancellation()
        _ = try await applyConversation(response, onlyIfPending: false)
    }
    
    private func applyConversation(
        _ response: ConversationResponse,
        onlyIfPending: Bool,
    ) async throws -> ConversationRefreshResult {
        let conversationID = response.conversationID
        let mapped = Self.mapConversationResponse(response, accountUserID: account.userID)
        let applied = try await userStore.applyConversationSync(
            conversation: mapped.conversation,
            participants: mapped.participants,
            participantSessions: mapped.participantSessions,
            condition: .refresh(requiresPendingJob: onlyIfPending),
        )
        guard let applied else {
            guard let current = try await userStore.conversations.fetch(id: conversationID) else {
                throw MessagingEngineError.invalidConversation(conversationID)
            }
            return ConversationRefreshResult(conversation: current, waitForProfiles: nil)
        }
        let missingCircleIDs = try await userStore.circles.updateConversationCircles(
            conversationID: conversationID,
            circles: response.circles.map { ($0.circleID, $0.createdAt) },
        )
        await eventBus.emit(.conversationSynced(conversationID: conversationID))
        logger.debug(
            category: "ConversationSynchronizer",
            message: "Synced conversation",
            metadata: [
                "conversationID": conversationID,
                "participants": "\(mapped.participants.count)",
            ],
        )
        for circleID in missingCircleIDs {
            await scheduleRefreshCircle(circleID: circleID)
        }
        // A background update also needs these profiles. Register their independent work here
        // and let callers await it after the conversation flight releases its permit.
        let waitForProfiles: (@Sendable () async throws -> Void)?
        do {
            waitForProfiles = try await prepareUserSync(ids: mapped.participants.map(\.userID), useQueue: true)
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw error
            }
            scheduleRecoveryScan()
            waitForProfiles = nil
        }
        return ConversationRefreshResult(conversation: applied, waitForProfiles: waitForProfiles)
    }
    
    func syncUsersIfNeeded(ids userIDs: [String]) async throws {
        let waitForProfiles = try await prepareUserSync(ids: userIDs, useQueue: !process.isAppExtension)
        try await waitForProfiles?()
    }
    
    private func prepareUserSync(
        ids userIDs: [String],
        useQueue: Bool,
    ) async throws -> (@Sendable () async throws -> Void)? {
        try Task.checkCancellation()
        let filtered = Array(
            Set(
                userIDs.filter { !$0.isEmpty && $0 != Self.systemUserID },
            ),
        )
        guard !filtered.isEmpty else {
            return nil
        }
        let missing = try await userStore.users.fetchMissingUserIDs(among: filtered)
        guard !missing.isEmpty else {
            return nil
        }
        let sortedMissing = missing.sorted()
        let key = "\(taskKeyPrefix)users:\(sortedMissing.joined(separator: ","))"
        let userStore = self.userStore
        let httpClient = self.httpClient
        try await userStore.users.setSyncPending(true, ids: sortedMissing)
        let performSync: @Sendable () async throws -> Void = {
            do {
                try Task.checkCancellation()
                // Another completed conversation may already have filled some of these profiles.
                let remaining = try await userStore.users.fetchMissingUserIDs(among: sortedMissing)
                if !remaining.isEmpty {
                    let responses = try await httpClient.fetchUsers(ids: remaining)
                    try Task.checkCancellation()
                    try await userStore.users.upsertProfiles(responses)
                }
                try await userStore.users.setSyncPending(false, ids: sortedMissing)
            } catch {
                await self.scheduleRecoveryScan()
                throw error
            }
        }
        if useQueue {
            return try await managedTasks.enqueueOrJoin(
                key: key,
                priority: .medium,
                retryPolicy: .none,
                operation: performSync,
            )
        }
        return performSync
    }
    
    private func createConversation(
        _ conversation: Conversation,
        fallbackRecipientID: String?,
    ) async throws -> Conversation {
        let category = conversation.category ?? ConversationCategory.contact.rawValue
        // FIXME: Membership can change after we read the participants and before the creation response is applied.
        // The POST can use the earlier list, and its response can overwrite the newer local membership.
        let existingParticipants = try await userStore.participants.fetchForConversationCreation(
            conversationID: conversation.conversationID,
        )
        var participantRequests = existingParticipants
            .filter { $0.userID != account.userID }
            .map { ParticipantRequest(userID: $0.userID, role: $0.role) }
        if participantRequests.isEmpty, category == ConversationCategory.contact.rawValue {
            for case let peerID? in [conversation.ownerID, fallbackRecipientID] where !peerID.isEmpty && peerID != account.userID {
                participantRequests = [ParticipantRequest(userID: peerID, role: "")]
                break
            }
        }
        guard !participantRequests.isEmpty else {
            let attachments = try await userStore.conversations.discardUncreatableConversation(
                id: conversation.conversationID,
                accountUserID: account.userID,
            )
            for attachment in attachments {
                try Task.checkCancellation()
                RecalledAttachment.remove(for: attachment, userStore: userStore, logger: logger)
            }
            throw MessagingEngineError.invalidConversation(conversation.conversationID)
        }
        let request = CreateConversationRequest(
            conversationID: conversation.conversationID,
            name: category == ConversationCategory.contact.rawValue ? nil : conversation.name,
            category: category,
            participants: participantRequests,
            randomID: nil,
        )
        try Task.checkCancellation()
        let response: ConversationResponse
        if process.isAppExtension {
            response = try await httpClient.conversations(request)
        } else {
            response = try await managedTasks.run(
                key: "\(taskKeyPrefix)create-conversation:\(conversation.conversationID)",
                priority: .medium,
                retryPolicy: .none,
            ) { [httpClient] in
                try await httpClient.conversations(request)
            }
        }
        try Task.checkCancellation()
        let mapped = Self.mapConversationResponse(response, accountUserID: account.userID)
        let applied = try await userStore.applyConversationSync(
            conversation: mapped.conversation,
            participants: mapped.participants,
            participantSessions: mapped.participantSessions,
            condition: .create,
        )
        guard let applied else {
            guard let current = try await userStore.conversations.fetch(id: conversation.conversationID) else {
                throw MessagingEngineError.invalidConversation(conversation.conversationID)
            }
            if current.status == ConversationStatus.start.rawValue {
                // The conversation still needs to be created. Keep the send job for the next attempt.
                throw MessagingEngineError.transportUnavailable
            }
            return current
        }
        let participantIDs = mapped.participants.map(\.userID)
        do {
            try await syncUsersIfNeeded(ids: participantIDs)
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw error
            }
        }
        await eventBus.emit(.conversationSynced(conversationID: conversation.conversationID))
        return applied
    }
    
    private static func mapConversationResponse(
        _ response: ConversationResponse,
        accountUserID: String,
    ) -> (conversation: Conversation, participants: [Participant], participantSessions: [ParticipantSession]?) {
        let ownerID: String
        if response.category == ConversationCategory.contact.rawValue {
            ownerID = response.participants.first(where: { $0.userID != accountUserID })?.userID
                ?? accountUserID
        } else {
            ownerID = response.creatorID
        }
        let hasLeftGroup = response.category == ConversationCategory.group.rawValue
            && !response.participants.contains { $0.userID == accountUserID }
        let conversation = Conversation(
            conversationID: response.conversationID,
            ownerID: ownerID,
            category: response.category,
            name: response.name,
            iconURL: response.iconURL,
            announcement: response.announcement,
            lastMessageID: nil,
            lastMessageCreatedAt: nil,
            lastReadMessageID: nil,
            unseenMessageCount: nil,
            status: (hasLeftGroup ? ConversationStatus.quit : .success).rawValue,
            draft: nil,
            muteUntil: response.muteUntil,
            codeURL: response.codeURL,
            pinTime: nil,
            expireIn: response.expireIn,
            createdAt: response.createdAt,
        )
        let participants = response.participants.map { participant in
            Participant(
                conversationID: response.conversationID,
                userID: participant.userID,
                role: participant.role,
                status: 0,
                createdAt: participant.createdAt,
            )
        }
        let createdAt = Date().rfc3339String()
        let participantSessions = response.participantSessions?.map { session in
            ParticipantSession(
                conversationID: response.conversationID,
                userID: session.userID,
                sessionID: session.sessionID,
                sentToServer: nil,
                createdAt: createdAt,
                publicKey: session.publicKey,
            )
        }
        return (conversation, participants, participantSessions)
    }
    
}

extension HTTPClient {
    
    package func fetchSignalSessions(userIDs: [String]) async throws -> [UserSessionResponse] {
        try Task.checkCancellation()
        let filtered = Array(Set(userIDs.filter { !$0.isEmpty && $0 != ConversationSynchronizer.systemUserID }))
        guard !filtered.isEmpty else {
            return []
        }
        return try await fetchSessions(userIDs: filtered)
    }
    
}
