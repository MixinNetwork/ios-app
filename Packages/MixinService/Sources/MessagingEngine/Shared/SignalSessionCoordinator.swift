import Foundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

actor SignalSessionCoordinator {
    
    static let minimumOneTimePreKeyCount = 500
    static let preKeyRefreshThrottleInterval: TimeInterval = 60
    static let defaultRPCTimeout: Duration = .seconds(10)
    static let maxChecksumRetryCount = 3
    
    private struct SessionKey: Hashable, Sendable {
        let userID: String
        let sessionID: String
    }
    
    private let account: MessagingAccountContext
    private let userStore: UserStore
    private let signalStore: SignalStore
    private let signalEngine: SignalProtocolEngine
    private let userDefaults: AccountUserDefaults
    private let webSocketClient: WebSocketClient
    private let conversationSynchronizer: ConversationSynchronizer
    private let cryptoGate: ConversationCryptoGate
    private let logger: MixinLogger
    
    private var isRefreshingPreKeys = false
    
    init(
        account: MessagingAccountContext,
        userStore: UserStore,
        signalStore: SignalStore,
        signalEngine: SignalProtocolEngine,
        userDefaults: AccountUserDefaults,
        webSocketClient: WebSocketClient,
        conversationSynchronizer: ConversationSynchronizer,
        cryptoGate: ConversationCryptoGate,
        logger: MixinLogger,
    ) {
        self.account = account
        self.userStore = userStore
        self.signalStore = signalStore
        self.signalEngine = signalEngine
        self.userDefaults = userDefaults
        self.webSocketClient = webSocketClient
        self.conversationSynchronizer = conversationSynchronizer
        self.cryptoGate = cryptoGate
        self.logger = logger
    }
    
    func ensurePairwiseSession(
        recipientID: String,
        sessionID: String?,
        deadline: ContinuousClock.Instant?,
    ) async throws -> Bool {
        let deviceID = SignalProtocolEngine.convertSessionIDToDeviceID(sessionID)
        if try await signalEngine.containsSession(userID: recipientID, deviceID: deviceID) {
            return true
        }
        let consumed = try await consumeSignalKeys(
            sessions: [BlazeMessageParamSession(userID: recipientID, sessionID: sessionID)],
            deadline: deadline,
        )
        guard let key = consumed.first else {
            logger.warning(
                category: "SignalSessionCoordinator",
                message: "No Signal key returned for recipient",
                metadata: [
                    "recipientID": recipientID,
                    "sessionID": sessionID ?? "",
                ],
            )
            return false
        }
        try await processSignalKey(key, for: recipientID)
        return true
    }
    
    func ensureSenderKeysDistributed(
        conversationID: String,
        deadline: ContinuousClock.Instant?,
    ) async throws -> String {
        try await cryptoGate.withLock(conversationID: conversationID) {
            try await self.ensureSenderKeysDistributedLocked(
                conversationID: conversationID,
                deadline: deadline,
            )
        }
    }
    
    func encryptOutgoingMessage(
        conversationID: String,
        plaintext: Data,
        deadline: ContinuousClock.Instant?,
    ) async throws -> (ciphertext: String, checksum: String) {
        try await cryptoGate.withLock(conversationID: conversationID) {
            let checksum = try await self.ensureSenderKeysDistributedLocked(
                conversationID: conversationID,
                deadline: deadline,
            )
            let ciphertext = try await self.signalEngine.encryptGroupMessage(
                groupID: conversationID,
                plaintext: plaintext,
            )
            return (ciphertext, checksum)
        }
    }
    
    @discardableResult
    func resendSenderKey(
        conversationID: String,
        recipientID: String,
        sessionID: String,
    ) async throws -> Bool {
        try await cryptoGate.withLock(conversationID: conversationID) {
            try await self.resendSenderKeyLocked(
                conversationID: conversationID,
                recipientID: recipientID,
                sessionID: sessionID,
            )
        }
    }
    
    func refreshOneTimePreKeysIfNeeded(conversationID: String?) async {
        guard !isRefreshingPreKeys else {
            return
        }
        isRefreshingPreKeys = true
        defer {
            isRefreshingPreKeys = false
        }
        do {
            try Task.checkCancellation()
            if let lastRefresh = userDefaults.crypto[.oneTimePrekeyRefreshDate],
               Date().timeIntervalSince(lastRefresh) < Self.preKeyRefreshThrottleInterval
            {
                return
            }
            userDefaults.crypto[.oneTimePrekeyRefreshDate] = Date()
            let countMessage = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .countSignalKeys,
                params: nil,
            )
            let countResponse = try await webSocketClient.request(
                countMessage,
                timeout: Self.defaultRPCTimeout,
            )
            guard case let .signalKeyCount(keyCount) = countResponse.data else {
                throw BlazeFramingError.decodingFailed
            }
            guard keyCount.oneTimePreKeysCount < Self.minimumOneTimePreKeyCount else {
                return
            }
            let uploadRequest = try await signalEngine.generateAndStoreSignalKeys(
                in: signalStore,
                userDefaults: userDefaults,
            )
            let syncMessage = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .syncSignalKeys,
                params: BlazeMessageParam(keys: uploadRequest),
            )
            _ = try await webSocketClient.request(
                syncMessage,
                timeout: Self.defaultRPCTimeout,
            )
            logger.info(
                category: "SignalSessionCoordinator",
                message: "Replenished Signal PreKeys",
                metadata: [
                    "previousCount": "\(keyCount.oneTimePreKeysCount)",
                    "conversationID": conversationID ?? "",
                ],
            )
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                return
            }
            logger.warning(
                category: "SignalSessionCoordinator",
                message: "Failed to refresh Signal PreKeys",
                metadata: [
                    "conversationID": conversationID ?? "",
                    "error": "\(error)",
                ],
            )
        }
    }
    
    private func ensureSenderKeysDistributedLocked(
        conversationID: String,
        deadline: ContinuousClock.Instant?,
    ) async throws -> String {
        try await ensureLocalSenderKey(conversationID: conversationID)
        var attempts = 0
        var needsInitialSync = true
        while true {
            try Task.checkCancellation()
            let snapshot = try await userStore.participantSessions.fetchSignalSendSnapshot(
                conversationID: conversationID,
                excludingSessionID: account.sessionID,
            )
            if needsInitialSync && !snapshot.hasAnyOtherSignalSession {
                needsInitialSync = false
                _ = try await conversationSynchronizer.syncConversation(conversationID: conversationID)
                continue
            }
            needsInitialSync = false
            attempts += 1
            let checksum = ConversationChecksumCalculator.checksum(sessionIDs: snapshot.sessionIDs)
            guard !snapshot.unsentSessions.isEmpty else {
                return checksum
            }
            
            var requestSignalKeyUsers: [BlazeMessageParamSession] = []
            var signalKeyMessages: [TransferMessage] = []
            for participant in snapshot.unsentSessions {
                let deviceID = SignalProtocolEngine.convertSessionIDToDeviceID(participant.sessionID)
                let hasSession = try await signalEngine.containsSession(
                    userID: participant.userID,
                    deviceID: deviceID,
                )
                if hasSession {
                    do {
                        let cipher = try await signalEngine.encryptSenderKey(
                            groupID: conversationID,
                            recipientID: participant.userID,
                            sessionID: participant.sessionID,
                        )
                        signalKeyMessages.append(
                            TransferMessage(
                                messageID: UUID().uuidString.lowercased(),
                                recipientID: participant.userID,
                                dataBase64: cipher,
                                status: nil,
                                sessionID: participant.sessionID,
                                expireAt: nil,
                            ),
                        )
                    } catch let error as SignalProtocolError where error == .noSession || error == .untrustedIdentity {
                        requestSignalKeyUsers.append(
                            BlazeMessageParamSession(
                                userID: participant.userID,
                                sessionID: participant.sessionID,
                            ),
                        )
                    }
                } else {
                    requestSignalKeyUsers.append(
                        BlazeMessageParamSession(
                            userID: participant.userID,
                            sessionID: participant.sessionID,
                        ),
                    )
                }
            }
            
            if !requestSignalKeyUsers.isEmpty {
                let consumed = try await consumeSignalKeys(
                    sessions: requestSignalKeyUsers,
                    deadline: deadline,
                )
                var usersWithKeys: Set<String> = []
                for key in consumed {
                    guard let recipientID = key.userID ?? (requestSignalKeyUsers.count == 1 ? requestSignalKeyUsers[0].userID : nil),
                          !recipientID.isEmpty
                    else {
                        continue
                    }
                    try await processSignalKey(key, for: recipientID)
                    let cipher = try await signalEngine.encryptSenderKey(
                        groupID: conversationID,
                        recipientID: recipientID,
                        sessionID: key.sessionID,
                    )
                    signalKeyMessages.append(
                        TransferMessage(
                            messageID: UUID().uuidString.lowercased(),
                            recipientID: recipientID,
                            dataBase64: cipher,
                            status: nil,
                            sessionID: key.sessionID,
                            expireAt: nil,
                        ),
                    )
                    usersWithKeys.insert(recipientID)
                }
                let unknownUpdates: [(userID: String, sessionID: String, status: Int?)] = requestSignalKeyUsers
                    .compactMap { requested in
                        guard let sessionID = requested.sessionID else {
                            return nil
                        }
                        // Legacy servers can return only some devices for a user. Retry the others on the next send.
                        guard !usersWithKeys.contains(requested.userID) else {
                            return nil
                        }
                        return (
                            userID: requested.userID,
                            sessionID: sessionID,
                            status: SenderKeyStatus.unknown.rawValue,
                        )
                    }
                if !unknownUpdates.isEmpty {
                    try await userStore.participantSessions.updateSentToServerBatch(
                        conversationID: conversationID,
                        updates: unknownUpdates,
                    )
                }
            }
            
            guard !signalKeyMessages.isEmpty else {
                return checksum
            }
            
            let param = BlazeMessageParam(
                conversationID: conversationID,
                messages: signalKeyMessages,
                conversationChecksum: checksum,
            )
            let blazeMessage = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .createSignalKeyMessage,
                params: param,
            )
            let timeout = try MessagingDeadline.remainingTimeout(
                defaultTimeout: Self.defaultRPCTimeout,
                deadline: deadline,
            )
            do {
                _ = try await webSocketClient.request(blazeMessage, timeout: timeout)
                let sentUpdates: [(userID: String, sessionID: String, status: Int?)] = signalKeyMessages
                    .compactMap { message in
                        guard let recipientID = message.recipientID, let sessionID = message.sessionID else {
                            return nil
                        }
                        return (
                            userID: recipientID,
                            sessionID: sessionID,
                            status: SenderKeyStatus.sent.rawValue,
                        )
                    }
                try await userStore.participantSessions.updateSentToServerBatch(
                    conversationID: conversationID,
                    updates: sentUpdates,
                )
                return checksum
            } catch WebSocketClient.RequestError.response(let apiError)
                where apiError == .invalidConversationChecksum && attempts < Self.maxChecksumRetryCount
            {
                _ = try await conversationSynchronizer.syncConversation(conversationID: conversationID)
                continue
            }
        }
    }
    
    private func resendSenderKeyLocked(
        conversationID: String,
        recipientID: String,
        sessionID: String,
    ) async throws -> Bool {
        for attempt in 0..<Self.maxChecksumRetryCount {
            try Task.checkCancellation()
            let conversation = try await userStore.conversations.fetch(id: conversationID)
            guard conversation?.status == ConversationStatus.success.rawValue,
                  try await userStore.participants.fetch(conversationID: conversationID, userID: recipientID) != nil
            else {
                throw MessagingEngineError.invalidConversation(conversationID)
            }
            try await ensureLocalSenderKey(conversationID: conversationID)
            let consumed = try await consumeSignalKeys(
                sessions: [BlazeMessageParamSession(userID: recipientID, sessionID: sessionID)],
                deadline: nil,
            )
            guard let key = consumed.first else {
                // A row with an empty session ID would break the conversation checksum.
                if !sessionID.isEmpty {
                    try await userStore.participantSessions.upsertSentToServer(
                        conversationID: conversationID,
                        userID: recipientID,
                        sessionID: sessionID,
                        status: SenderKeyStatus.unknown.rawValue,
                        createdAt: Date().rfc3339String(),
                    )
                }
                return false
            }
            try await processSignalKey(key, for: recipientID)
            let cipher = try await signalEngine.encryptSenderKey(
                groupID: conversationID,
                recipientID: recipientID,
                sessionID: sessionID,
            )
            let signalKeyMessage = TransferMessage(
                messageID: UUID().uuidString.lowercased(),
                recipientID: recipientID,
                dataBase64: cipher,
                status: nil,
                sessionID: sessionID,
                expireAt: nil,
            )
            let sessionIDs = try await userStore.participantSessions.fetchSessionIDs(
                conversationID: conversationID,
            )
            let checksum = ConversationChecksumCalculator.checksum(sessionIDs: sessionIDs)
            let param = BlazeMessageParam(
                conversationID: conversationID,
                messages: [signalKeyMessage],
                conversationChecksum: checksum,
            )
            let blazeMessage = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .createSignalKeyMessage,
                params: param,
            )
            do {
                _ = try await webSocketClient.request(blazeMessage, timeout: Self.defaultRPCTimeout)
                try await userStore.participantSessions.upsertSentToServer(
                    conversationID: conversationID,
                    userID: recipientID,
                    sessionID: sessionID,
                    status: SenderKeyStatus.sent.rawValue,
                    createdAt: Date().rfc3339String(),
                )
                return true
            } catch WebSocketClient.RequestError.response(let apiError)
                where apiError == .invalidConversationChecksum && attempt + 1 < Self.maxChecksumRetryCount
            {
                _ = try await conversationSynchronizer.syncConversation(conversationID: conversationID)
                continue
            }
        }
        return false
    }
    
    private func ensureLocalSenderKey(conversationID: String) async throws {
        let existingPublicKey = try await signalEngine.getSenderKeyPublic(
            groupID: conversationID,
            userID: account.userID,
            sessionID: nil,
        )
        if existingPublicKey == nil {
            // Clear delivery flags before generating a replacement. A restart can safely repeat both steps.
            try await userStore.participantSessions.resetSentToServer(conversationID: conversationID)
        }
        try await signalEngine.ensureSenderKeyExists(groupID: conversationID)
    }
    
    private func processSignalKey(_ key: ConsumeSignalKeyResponse, for recipientID: String) async throws {
        let bundle = try key.makePreKeyBundle()
        do {
            try await signalEngine.processPreKeyBundle(bundle, for: recipientID)
        } catch SignalProtocolError.invalidKey, SignalProtocolError.invalidArgument {
            // Unlike a broken local sender key, which also gives `invalidKey` but is replaced on retry,
            // the recipient's key can't be fixed here.
            throw ConsumeSignalKeyResponse.BundleConversionError.rejected
        }
    }
    
    private func consumeSignalKeys(
        sessions: [BlazeMessageParamSession],
        deadline: ContinuousClock.Instant?,
    ) async throws -> [ConsumeSignalKeyResponse] {
        guard !sessions.isEmpty else {
            return []
        }
        let timeout = try MessagingDeadline.remainingTimeout(
            defaultTimeout: Self.defaultRPCTimeout,
            deadline: deadline,
        )
        let blazeMessage = BlazeMessage(
            id: UUID().uuidString.lowercased(),
            action: .consumeSessionSignalKeys,
            params: BlazeMessageParam(recipients: sessions),
        )
        let response = try await webSocketClient.request(blazeMessage, timeout: timeout)
        guard let payload = response.data else {
            return []
        }
        guard case let .signalKeys(keys) = payload else {
            throw BlazeFramingError.decodingFailed
        }
        let requested = Set(sessions.map { SessionKey(userID: $0.userID, sessionID: $0.sessionID ?? "") })
        var seen: Set<SessionKey> = []
        return keys.filter { key in
            // Older single-recipient responses may omit the user ID. Never infer a device ID.
            let userID = key.userID ?? (sessions.count == 1 ? sessions[0].userID : "")
            let target = SessionKey(userID: userID, sessionID: key.sessionID ?? "")
            guard requested.contains(target) else {
                // Requesting again gives the same keys. Go on as if there were no key for the session.
                logger.warning(
                    category: "SignalSessionCoordinator",
                    message: "Ignoring Signal key of a session not requested",
                    metadata: [
                        "userID": userID,
                        "sessionID": target.sessionID,
                    ],
                )
                return false
            }
            return seen.insert(target).inserted
        }
    }
    
}
