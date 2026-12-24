import Foundation
import MessagingCrypto
import MixinAuth
import MixinFoundation
import MixinStorage
import MixinTransport

public actor MessagingEngine {
    
    public enum DrainOutcome: Sendable, Equatable {
        /// No eligible upload or outgoing message jobs remain.
        case drained
        /// The time budget expired. Durable jobs can be resumed on the next activation.
        case deadlineReached
    }
    
    public static let defaultCallTimeoutInterval: TimeInterval = 60
    
    private static let listPendingTimeout: Duration = .seconds(10)
    private static let listPendingBaseRetryDelay: Duration = .milliseconds(500)
    private static let listPendingMaxRetryDelay: Duration = .seconds(8)
    
    public nonisolated let account: MessagingAccountContext
    public nonisolated let process: ProcessProfile
    public nonisolated let capabilities: MessagingCapabilities
    private let receivePipeline: ReceivePipeline?
    private let sendPipeline: SendPipeline?
    private let controlSender: ControlMessageSender
    package nonisolated let attachmentPipeline: AttachmentTransferPipeline?
    private let expiredMessageScheduler: ExpiredMessageScheduler?
    
    private let conversationSynchronizer: ConversationSynchronizer
    private let jobScheduler: JobScheduler
    private let storage: StorageCluster
    private let webSocketClient: WebSocketClient
    private let eventBus: MessagingEventBus
    private let logger: MixinLogger
    
    private var isStarted = false
    private var lifecycleGeneration: UInt64 = 0
    private var activeStartTask: (generation: UInt64, task: Task<Void, Never>)?
    private var activeTeardownTask: (id: UUID, task: Task<Void, Never>)?
    private var extensionOperations: [UUID: (
        cancel: @Sendable () -> Void,
        wait: @Sendable () async -> Void,
    )] = [:]
    private var eventLoopTask: Task<Void, Never>?
    private var connectedBootstrapTask: Task<Void, Never>?
    private var completedBootstrapGeneration: UInt64?
    private var bootstrapWaiters: [UUID: (minGeneration: UInt64, continuation: CheckedContinuation<Void, any Error>)] = [:]
    
    package init(
        account: MessagingAccountContext,
        storage: StorageCluster,
        httpClient: HTTPClient,
        webSocketClient: WebSocketClient,
        signalEngine: SignalProtocolEngine,
        managedTasks: ManagedTaskQueue,
        logger: MixinLogger,
        reporter: MixinErrorReporter,
    ) throws(StorageError) {
        try storage.userStore.restoreDesktopSession(loginID: account.sessionID)
        self.account = account
        let process = storage.lease.profile
        self.process = process
        let capabilities = MessagingCapabilities.default(for: process)
        self.capabilities = capabilities
        self.storage = storage
        self.webSocketClient = webSocketClient
        let eventBus = MessagingEventBus(httpClient: httpClient)
        self.eventBus = eventBus
        self.logger = logger
        
        let cryptoGate = ConversationCryptoGate()
        let conversationSynchronizer = ConversationSynchronizer(
            account: account,
            process: process,
            userStore: storage.userStore,
            httpClient: httpClient,
            managedTasks: managedTasks,
            eventBus: eventBus,
            logger: logger,
        )
        self.conversationSynchronizer = conversationSynchronizer
        let coordinator = SignalSessionCoordinator(
            account: account,
            userStore: storage.userStore,
            signalStore: storage.signalStore,
            signalEngine: signalEngine,
            userDefaults: storage.userDefaults,
            webSocketClient: webSocketClient,
            conversationSynchronizer: conversationSynchronizer,
            cryptoGate: cryptoGate,
            logger: logger,
        )
        let ackDispatcher = AckDispatcher(
            userStore: storage.userStore,
            httpClient: httpClient,
            logger: logger,
        )
        let signalControlChannel = SignalControlChannel(
            process: process,
            userStore: storage.userStore,
            signalStore: storage.signalStore,
            webSocketClient: webSocketClient,
            conversationSynchronizer: conversationSynchronizer,
            signalCoordinator: coordinator,
            eventBus: eventBus,
            logger: logger,
        )
        let extensionSessionChannel = ExtensionSessionChannel(
            account: account,
            process: process,
            userStore: storage.userStore,
            userDefaults: storage.userDefaults,
            webSocketClient: webSocketClient,
            logger: logger,
        )
        let callSignalingChannel = CallSignalingChannel(
            account: account,
            process: process,
            lease: storage.lease,
            userStore: storage.userStore,
            httpClient: httpClient,
            webSocketClient: webSocketClient,
            conversationSynchronizer: conversationSynchronizer,
            signalCoordinator: coordinator,
            logger: logger.withDomain(.call),
        )
        let jobScheduler = JobScheduler(
            userStore: storage.userStore,
            userDefaults: storage.userDefaults,
            ackDispatcher: ackDispatcher,
            signalControl: signalControlChannel,
            extensionSession: extensionSessionChannel,
            callSignaling: callSignalingChannel,
            webSocketClient: webSocketClient,
            eventBus: eventBus,
        )
        self.jobScheduler = jobScheduler
        let messageStatusSynchronizer = MessageStatusSynchronizer(
            account: account,
            userStore: storage.userStore,
            userDefaults: storage.userDefaults,
            httpClient: httpClient,
            eventBus: eventBus,
            logger: logger,
        )
        let controlSender = ControlMessageSender(
            account: account,
            process: process,
            jobScheduler: jobScheduler,
            extensionSession: extensionSessionChannel,
            callSignaling: callSignalingChannel,
            signalCoordinator: coordinator,
            messageStatusSynchronizer: messageStatusSynchronizer,
        )
        self.controlSender = controlSender
        let sessionPrivateKey = webSocketClient.sessionPrivateKey
        
        let attachmentPipeline: AttachmentTransferPipeline?
        if process == .mainApp || process == .shareExtension {
            attachmentPipeline = AttachmentTransferPipeline(
                account: account,
                process: process,
                lease: storage.lease,
                userStore: storage.userStore,
                userDefaults: storage.userDefaults,
                httpClient: httpClient,
                jobScheduler: jobScheduler,
                eventBus: eventBus,
                logger: logger,
            )
        } else {
            attachmentPipeline = nil
        }
        self.attachmentPipeline = attachmentPipeline
        
        let expiredMessageScheduler: ExpiredMessageScheduler?
        if process == .mainApp {
            expiredMessageScheduler = ExpiredMessageScheduler(
                account: account,
                lease: storage.lease,
                userStore: storage.userStore,
                userDefaults: storage.userDefaults,
                attachmentPipeline: attachmentPipeline,
                eventBus: eventBus,
                logger: logger,
            )
        } else {
            expiredMessageScheduler = nil
        }
        self.expiredMessageScheduler = expiredMessageScheduler
        
        jobScheduler.attachPhase4Schedulers(
            attachmentPipeline: attachmentPipeline,
            expiredMessageScheduler: expiredMessageScheduler,
        )
        messageStatusSynchronizer.setExpiredMessageScheduler(expiredMessageScheduler)
        
        let sendPipeline: SendPipeline?
        if capabilities.contains(.send) {
            sendPipeline = SendPipeline(
                account: account,
                sessionPrivateKey: sessionPrivateKey,
                lease: storage.lease,
                userStore: storage.userStore,
                userDefaults: storage.userDefaults,
                signalEngine: signalEngine,
                webSocketClient: webSocketClient,
                conversationSynchronizer: conversationSynchronizer,
                signalCoordinator: coordinator,
                jobScheduler: jobScheduler,
                attachmentPipeline: attachmentPipeline,
                expiredMessageScheduler: expiredMessageScheduler,
                eventBus: eventBus,
                logger: logger,
                reporter: reporter,
            )
        } else {
            sendPipeline = nil
        }
        self.sendPipeline = sendPipeline
        
        if capabilities.contains(.receive) {
            self.receivePipeline = ReceivePipeline(
                account: account,
                sessionPrivateKey: sessionPrivateKey,
                lease: storage.lease,
                userStore: storage.userStore,
                signalStore: storage.signalStore,
                stagingStore: storage.stagingStore,
                userDefaults: storage.userDefaults,
                signalEngine: signalEngine,
                conversationSynchronizer: conversationSynchronizer,
                cryptoGate: cryptoGate,
                messageStatusSynchronizer: messageStatusSynchronizer,
                controlSender: controlSender,
                jobScheduler: jobScheduler,
                attachmentPipeline: attachmentPipeline,
                expiredMessageScheduler: expiredMessageScheduler,
                eventBus: eventBus,
                logger: logger,
                reporter: reporter,
            )
        } else {
            self.receivePipeline = nil
        }
    }
    
    deinit {
        eventLoopTask?.cancel()
        connectedBootstrapTask?.cancel()
        for waiter in bootstrapWaiters.values {
            waiter.continuation.resume(throwing: MessagingEngineError.lifecycleInterrupted)
        }
    }
    
    public func events() async -> AsyncStream<MessagingEvent> {
        await eventBus.events()
    }
    
    package func start() async {
        while let activeTeardown = activeTeardownTask {
            await activeTeardown.task.value
        }
        await beginStart()?.value
    }
    
    package func teardown() async {
        while true {
            if let activeTeardown = activeTeardownTask {
                await activeTeardown.task.value
                if !isStarted && activeStartTask == nil {
                    return
                }
                continue
            }
            lifecycleGeneration &+= 1
            isStarted = false
            let pendingStart = activeStartTask?.task
            let teardownID = UUID()
            let task = Task {
                await self.performTeardown(id: teardownID, pendingStart: pendingStart)
            }
            activeTeardownTask = (teardownID, task)
            await task.value
            return
        }
    }
    
    /// Persists the outgoing message and queues its work for delivery.
    public func enqueue(
        _ request: OutgoingMessageRequest,
    ) async throws(MessagingEngineError) -> Message {
        guard let sendPipeline else {
            throw .capabilityDisabled(.send)
        }
        let message = try await sendPipeline.enqueueOutgoing(request)
        if process == .shareExtension,
           message.mediaStatus == MediaStatus.pending.rawValue,
           storage.lease.isActive
        {
            storage.userDefaults.user[.hasRestoreUploadAttachment] = true
        }
        return message
    }
    
    public func sendDeviceTransferCommand(
        _ content: String,
        conversationID: String,
        sessionID: String,
    ) async throws(MessagingEngineError) {
        try await controlSender.sendDeviceTransferCommand(
            content,
            conversationID: conversationID,
            sessionID: sessionID,
        )
    }
    
    public func sendWebRTCSignal(
        _ request: WebRTCSignalRequest,
        timeout: Duration,
    ) async throws(MessagingEngineError) {
        try await controlSender.sendWebRTCSignal(request, timeout: timeout)
    }
    
    public func enqueueWebRTCSignal(
        _ request: WebRTCSignalRequest,
    ) async throws(MessagingEngineError) {
        try await controlSender.enqueueWebRTCSignal(request)
    }
    
    public func setQueuedWebRTCSignalPolicy(
        _ policy: (@Sendable (MessageCategory) async -> Bool)?,
    ) async {
        await controlSender.setQueuedWebRTCSignalPolicy(policy)
    }
    
    public func sendKrakenRequest(
        _ request: KrakenRequest,
        timeout: Duration,
    ) async throws(MessagingEngineError) -> BlazeMessageData {
        try await controlSender.sendKrakenRequest(request, timeout: timeout)
    }
    
    public func listKrakenPeers(
        conversationID: String,
        timeout: Duration,
    ) async throws(MessagingEngineError) -> [KrakenPeer] {
        try await controlSender.listKrakenPeers(
            conversationID: conversationID,
            timeout: timeout,
        )
    }
    
    public func turnServers() async throws(MessagingEngineError) -> [TURNServerResponse] {
        try await controlSender.turnServers()
    }
    
    public func createPendingConversation(conversationID: String) async throws {
        _ = try await conversationSynchronizer.ensureConversationReadyForSending(
            conversationID: conversationID,
            fallbackRecipientID: nil,
        )
    }
    
    public func syncConversation(conversationID: String) async throws -> Conversation {
        try await conversationSynchronizer.syncConversation(conversationID: conversationID)
    }
    
    public func refreshGroup(conversationID: String) async throws {
        guard let group = try await storage.userStore.conversations.fetch(id: conversationID),
              group.category == ConversationCategory.group.rawValue,
              group.status != ConversationStatus.start.rawValue else {
            return
        }
        do {
            try await conversationSynchronizer.syncConversation(conversationID: conversationID)
        } catch HTTPClient.HTTPClientError.response(let rejection) where rejection == .forbidden || rejection == .notFound {
            try await exitGroup(conversationID: conversationID)
        }
    }
    
    public func exitGroup(conversationID: String) async throws {
        try Task.checkCancellation()
        try await storage.userStore.conversations.exitGroup(conversationID: conversationID, userID: account.userID)
        await eventBus.emit(.groupParticipantsChanged(conversationID: conversationID))
        await eventBus.emit(.conversationStatusChanged(conversationID: conversationID, status: .quit))
    }
    
    public func updateGroupInviteLink(conversationID: String, codeURL: String) async throws {
        try Task.checkCancellation()
        try await storage.userStore.conversations.updateCodeURL(conversationID: conversationID, codeURL: codeURL)
        await eventBus.emit(.conversationSynced(conversationID: conversationID))
    }
    
    public func ensureSenderKeysDistributed(
        conversationID: String,
        deadline: ContinuousClock.Instant?,
    ) async throws(MessagingEngineError) {
        try await controlSender.ensureSenderKeysDistributed(
            conversationID: conversationID,
            deadline: deadline,
        )
    }
    
    public func requestResendSenderKey(
        conversationID: String,
        recipientID: String,
        messageID: String?,
        sessionID: String?,
    ) async throws(MessagingEngineError) {
        try await controlSender.requestResendSenderKey(
            conversationID: conversationID,
            recipientID: recipientID,
            messageID: messageID,
            sessionID: sessionID,
        )
    }
    
    public func drainPendingCallSignals(
        callTimeout: TimeInterval,
        now: Date,
    ) async throws(MessagingEngineError) -> [IncomingCallSignal] {
        guard process == .mainApp, let receivePipeline else {
            throw .capabilityDisabled(.receive)
        }
        return try await receivePipeline.drainPendingCallSignals(
            callTimeout: callTimeout,
            now: now,
        )
    }
    
    @discardableResult
    public func recordCallHistoryMessage(
        _ draft: LocalCallHistoryDraft,
    ) async throws(MessagingEngineError) -> Message? {
        guard storage.lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard !draft.messageID.isEmpty else {
            throw .invalidMessage("Call history message ID must not be empty")
        }
        guard !draft.conversationID.isEmpty else {
            throw .invalidConversation(draft.conversationID)
        }
        guard !draft.userID.isEmpty else {
            throw .invalidMessage("Call history user ID must not be empty")
        }
        guard draft.category.isCall else {
            throw .invalidMessage("Unsupported call history category: \(draft.category.rawValue)")
        }
        let createdAt = draft.createdAt.flatMap { $0.isEmpty ? nil : $0 }
            ?? DateFormatter.iso8601Full.string(from: Date())
        let message = Message(
            messageID: draft.messageID,
            conversationID: draft.conversationID,
            userID: draft.userID,
            category: draft.category.rawValue,
            content: nil,
            mediaURL: nil,
            mediaMimeType: nil,
            mediaSize: nil,
            mediaDuration: draft.mediaDuration,
            mediaWidth: nil,
            mediaHeight: nil,
            mediaHash: nil,
            mediaKey: nil,
            mediaDigest: nil,
            mediaStatus: nil,
            mediaWaveform: nil,
            thumbImage: nil,
            thumbURL: nil,
            status: draft.status.rawValue,
            action: nil,
            participantID: nil,
            snapshotID: nil,
            name: nil,
            stickerID: nil,
            sharedUserID: nil,
            quoteMessageID: draft.quoteMessageID.flatMap { $0.isEmpty ? nil : $0 },
            quoteContent: nil,
            createdAt: createdAt,
            albumID: nil,
            caption: nil,
        )
        do {
            let result = try await storage.userStore.insertLocalCallHistoryMessage(
                message,
                accountUserID: account.userID,
                isDisappearing: draft.isDisappearing,
            )
            guard result.inserted else {
                return nil
            }
            await eventBus.emit(
                .messageInserted(
                    messageID: message.messageID,
                    conversationID: message.conversationID,
                    origin: .local,
                ),
            )
            if result.expireIn > 0 {
                await expiredMessageScheduler?.scheduleCheck()
            }
            return message
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    public func recallMessage(
        messageID: String,
        conversationID: String,
    ) async throws(MessagingEngineError) {
        guard let sendPipeline else {
            throw .capabilityDisabled(.send)
        }
        try await sendPipeline.recallMessage(
            messageID: messageID,
            conversationID: conversationID,
        )
    }
    
    public func pinMessages(
        messageIDs: [String],
        conversationID: String,
    ) async throws(MessagingEngineError) {
        guard let sendPipeline else {
            throw .capabilityDisabled(.send)
        }
        try await sendPipeline.pinMessages(
            messageIDs: messageIDs,
            conversationID: conversationID,
        )
    }
    
    public func unpinMessages(
        messageIDs: [String],
        conversationID: String,
    ) async throws(MessagingEngineError) {
        guard let sendPipeline else {
            throw .capabilityDisabled(.send)
        }
        try await sendPipeline.unpinMessages(
            messageIDs: messageIDs,
            conversationID: conversationID,
        )
    }
    
    public func markConversationRead(conversationID: String) async throws(MessagingEngineError) {
        let limit = 500
        while !Task.isCancelled {
            let receipts = try await markConversationMessagesRead(conversationID: conversationID, limit: limit)
            if receipts.count < limit {
                break
            }
        }
    }
    
    public func markConversationMessagesRead(
        conversationID: String,
        limit: Int,
    ) async throws(MessagingEngineError) -> [UserStore.ReadMessageReceipt] {
        try await controlSender.markConversationMessagesRead(
            conversationID: conversationID,
            limit: limit,
        )
    }
    
    @discardableResult
    public func markMentionRead(
        conversationID: String,
        messageID: String,
    ) async throws(MessagingEngineError) -> Bool {
        try await controlSender.markMentionRead(
            conversationID: conversationID,
            messageID: messageID,
        )
    }
    
    public func markAudioRead(messageID: String) async throws(StorageError) {
        let messages = storage.userStore.messages
        guard let message = try await messages.fetch(id: messageID),
              message.category.hasSuffix("_AUDIO"), message.mediaStatus == MediaStatus.done.rawValue,
              try await messages.updateMediaStatusIfEligible(id: messageID, mediaStatus: MediaStatus.read.rawValue) else {
            return
        }
        await eventBus.emit(.messageMediaStatusUpdated(
            messageID: messageID,
            conversationID: message.conversationID,
            mediaStatus: .read,
            mediaURL: message.mediaURL,
        ))
    }
    
    public func refreshUsers(ids: [String]) async {
        await conversationSynchronizer.scheduleRefreshUsers(ids: ids)
    }
    
    public func refreshInscription(hash: String) async throws {
        _ = try await conversationSynchronizer.fetchAndSaveInscription(inscriptionHash: hash)
    }
    
    public func refreshInscription(snapshotID: String, messageID: String) async throws(StorageError) {
        guard let hash = try await storage.userStore.safeSnapshots.fetch(id: snapshotID)?.inscriptionHash else {
            return
        }
        await conversationSynchronizer.scheduleRefreshInscription(
            inscriptionHash: hash,
            messageID: messageID,
            snapshotID: snapshotID,
        )
    }
    
    public func deleteMessages(conversationID: String, ids: [String]) async throws {
        guard let expiredMessageScheduler else {
            throw MessagingEngineError.capabilityDisabled(.receive)
        }
        try await expiredMessageScheduler.delete(conversationID: conversationID, messageIDs: ids, deleteConversation: false)
    }
    
    public func clearChat(conversationID: String) async throws {
        guard let expiredMessageScheduler else {
            throw MessagingEngineError.capabilityDisabled(.receive)
        }
        try await expiredMessageScheduler.delete(
            conversationID: conversationID,
            messageIDs: nil,
            deleteConversation: false,
        )
    }
    
    public func updateExpiration(conversationID: String, expireIn: Int64) async throws {
        try await storage.userStore.conversations.updateExpireIn(id: conversationID, expireIn: expireIn)
        await eventBus.emit(.conversationExpireInChanged(conversationID: conversationID, expireIn: expireIn))
    }
    
    public func saveConversation(_ response: ConversationResponse) async throws {
        try await conversationSynchronizer.saveConversation(response)
    }
    
    public func deleteChat(conversationID: String) async throws {
        guard let expiredMessageScheduler else {
            throw MessagingEngineError.capabilityDisabled(.receive)
        }
        try await expiredMessageScheduler.delete(conversationID: conversationID, messageIDs: nil, deleteConversation: true)
    }
    
    @discardableResult
    public func processExpiredMessagesNow() async throws(MessagingEngineError) -> Int {
        guard let expiredMessageScheduler else {
            throw .capabilityDisabled(.receive)
        }
        return try await expiredMessageScheduler.processExpiredMessagesNow()
    }
    
    /// Main App background grace drain: returns immediately when no outgoing messages or
    /// attachment uploads are pending/in-flight; otherwise waits until queues settle or `deadline`
    /// expires, then performs a best-effort HTTP ACK flush.
    package func drainOutgoingForBackground(
        until deadline: ContinuousClock.Instant,
    ) async {
        guard isStarted, storage.lease.isActive, !Task.isCancelled else {
            return
        }
        let clock = ContinuousClock()
        guard clock.now < deadline else {
            return
        }
        guard await hasActiveOrPendingOutgoingWork() else {
            return
        }
        while !Task.isCancelled && storage.lease.isActive && clock.now < deadline {
            let hasWork = await hasActiveOrPendingOutgoingWork()
            guard hasWork else {
                break
            }
            let remaining = clock.now.duration(to: deadline)
            let interval: Duration = remaining < .milliseconds(100) ? remaining : .milliseconds(100)
            guard interval > .zero else {
                break
            }
            do {
                try await Task.sleep(for: interval)
            } catch {
                return
            }
        }
        guard !Task.isCancelled, storage.lease.isActive, clock.now < deadline else {
            return
        }
        await controlSender.flushAcks(deadline: deadline)
    }
    
    /// Main App headless sync for silent push: ensures pipelines and WebSocket are running,
    /// waits for `LIST_PENDING_MESSAGES` and `ReceivePipeline` to drain `StagingStore` within
    /// `deadline`, and flushes HTTP ACKs.
    package func syncPendingMessages(
        until deadline: ContinuousClock.Instant,
    ) async throws(MessagingEngineError) {
        guard let receivePipeline else {
            throw .capabilityDisabled(.receive)
        }
        guard storage.lease.isActive else {
            throw .lifecycleInterrupted
        }
        do {
            try await MessagingDeadline.run(until: deadline) {
                try Task.checkCancellation()
                let priorGeneration = await self.webSocketClient.currentConnectionGeneration
                await self.start()
                try Task.checkCancellation()
                await self.webSocketClient.start()
                try await self.webSocketClient.waitUntilConnected()
                try Task.checkCancellation()
                let targetGeneration = await self.webSocketClient.currentConnectionGeneration
                    ?? priorGeneration
                    ?? 0
                try await self.waitForBootstrap(minGeneration: targetGeneration)
                try Task.checkCancellation()
                
                let clock = ContinuousClock()
                let settleWindow: Duration = .seconds(1)
                var lastGeneration = await receivePipeline.currentStagingGeneration()
                var idleSince: ContinuousClock.Instant?
                
                while !Task.isCancelled && self.storage.lease.isActive && clock.now < deadline {
                    let generation = await receivePipeline.currentStagingGeneration()
                    let pendingCount = try await self.storage.stagingStore.count()
                    if pendingCount > 0 || generation != lastGeneration {
                        lastGeneration = generation
                        idleSince = nil
                    } else {
                        let now = clock.now
                        if let idleStart = idleSince {
                            if idleStart.duration(to: now) >= settleWindow {
                                break
                            }
                        } else {
                            idleSince = now
                        }
                    }
                    let remaining = clock.now.duration(to: deadline)
                    let interval: Duration = remaining < .milliseconds(100) ? remaining : .milliseconds(100)
                    guard interval > .zero else {
                        break
                    }
                    try await Task.sleep(for: interval)
                }
                try Task.checkCancellation()
                await self.controlSender.flushAcks(deadline: deadline)
            }
        } catch is CancellationError where !Task.isCancelled && ContinuousClock.now >= deadline {
            guard storage.lease.isActive else {
                throw .lifecycleInterrupted
            }
            return
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    private func hasActiveOrPendingOutgoingWork() async -> Bool {
        if let sendPipeline,
           (try? await sendPipeline.hasActiveOrPendingOutgoingWork()) == true
        {
            return true
        }
        if let attachmentPipeline,
           (try? await attachmentPipeline.hasActiveOrPendingUploads()) == true
        {
            return true
        }
        if await controlSender.hasPendingCallJobs() {
            return true
        }
        return false
    }
    
    /// Notification Service Extension entry point: checks local storage and catches up pending
    /// messages strictly up to `messageID` within `deadline`. Background HTTP ACKs continue
    /// asynchronously while the shared session stays active, and a bounded flush runs before
    /// graceful session teardown.
    public func processNotificationMessage(
        messageID: String,
        conversationID: String?,
        deadline: ContinuousClock.Instant,
    ) async throws(MessagingEngineError) -> Message? {
        guard let receivePipeline else {
            throw .capabilityDisabled(.receive)
        }
        return try await runExtensionOperation { [self] in
            do {
                return try await MessagingDeadline.run(until: deadline) {
                    let message: Message?
                    if try await self.storage.userStore.messageHistory.messageHistoryExists(messageID: messageID) {
                        message = nil
                    } else if let existing = try await self.storage.userStore.messages.fetch(id: messageID) {
                        message = existing
                    } else {
                        if try await self.storage.stagingStore.fetch(messageID: messageID) == nil {
                            try await self.prepareExtensionConnection()
                        }
                        message = try await receivePipeline.processUntilMessage(
                            messageID: messageID,
                            deadline: deadline,
                        )
                    }
                    try Task.checkCancellation()
                    return message
                }
            } catch is CancellationError where !Task.isCancelled && ContinuousClock.now >= deadline {
                return try await storage.userStore.messages.fetch(id: messageID)
            }
        }
    }
    
    /// Best-effort bounded HTTP ACK flush invoked before graceful Notification Service Extension
    /// session teardown.
    package func flushNotificationAcknowledgements(until deadline: ContinuousClock.Instant) async {
        guard storage.lease.isActive, activeTeardownTask == nil, !Task.isCancelled else {
            return
        }
        await controlSender.flushAcks(deadline: deadline)
    }
    
    /// Share Extension entry point: connects on demand if outgoing jobs exist and drains within
    /// `deadline` without sending `LIST_PENDING_MESSAGES` or ACKing unsolicited inbound frames.
    public func drainOutgoingMessages(
        until deadline: ContinuousClock.Instant,
    ) async throws(MessagingEngineError) -> DrainOutcome {
        guard let sendPipeline else {
            throw .capabilityDisabled(.send)
        }
        return try await runExtensionOperation {
            do {
                return try await MessagingDeadline.run(until: deadline) {
                    if let attachmentPipeline = self.attachmentPipeline,
                       try await attachmentPipeline.hasPendingUploadJobs()
                    {
                        try await attachmentPipeline.drainUploads(deadline: deadline)
                    }
                    guard try await sendPipeline.hasPendingOutgoingJobs() else {
                        try Task.checkCancellation()
                        return ContinuousClock.now < deadline ? .drained : .deadlineReached
                    }
                    try await self.prepareExtensionConnection()
                    return try await sendPipeline.drainOutgoing(deadline: deadline)
                }
            } catch is CancellationError where !Task.isCancelled && ContinuousClock.now >= deadline {
                guard self.storage.lease.isActive else {
                    throw MessagingEngineError.lifecycleInterrupted
                }
                if self.process == .shareExtension,
                   let attachmentPipeline = self.attachmentPipeline,
                   (try? await attachmentPipeline.hasPendingUploadJobs()) == true
                {
                    self.storage.userDefaults.user[.hasRestoreUploadAttachment] = true
                }
                return .deadlineReached
            }
        }
    }
    
    public func enqueueSharedItems(
        _ items: [SharedMediaInput],
        conversationID: String,
        recipientID: String?,
    ) async throws(MessagingEngineError) -> [Message] {
        guard let sendPipeline else {
            throw .capabilityDisabled(.send)
        }
        guard storage.lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard !conversationID.isEmpty else {
            throw .invalidConversation(conversationID)
        }
        guard !items.isEmpty else {
            return []
        }
        
        let conversation: Conversation?
        let security: OutgoingTransportSecurity
        do {
            conversation = try await storage.userStore.conversations.fetch(id: conversationID)
            if conversation?.status == ConversationStatus.quit.rawValue {
                throw MessagingEngineError.invalidConversation(conversationID)
            }
            security = try await ShareMediaPreparer.resolveOutgoingSecurity(
                conversation: conversation,
                recipientID: recipientID,
                userStore: storage.userStore,
            )
        } catch {
            throw MessagingEngineError.map(error)
        }
        
        let expireIn: Int64
        if conversation?.status == ConversationStatus.success.rawValue {
            expireIn = conversation?.expireIn ?? 0
        } else {
            expireIn = 0
        }
        
        let storageLocation = AttachmentStorageLocation(
            accountDirectoryURL: storage.userStore.databaseURL.deletingLastPathComponent(),
        )
        let preparer = ShareMediaPreparer(storageLocation: storageLocation)
        var enqueuedMessages: [Message] = []
        enqueuedMessages.reserveCapacity(items.count)
        var hasPendingUploads = false
        
        for item in items {
            if Task.isCancelled || !storage.lease.isActive {
                throw .lifecycleInterrupted
            }
            let prepared = try await preparer.prepare(
                messageID: UUID().uuidString.lowercased(),
                input: item,
                conversationID: conversationID,
                recipientID: recipientID,
                security: security,
                expireIn: expireIn,
            )
            do {
                let message = try await sendPipeline.enqueueOutgoing(prepared.request)
                enqueuedMessages.append(message)
                if prepared.requiresUpload {
                    hasPendingUploads = true
                }
            } catch {
                for fileURL in prepared.createdFileURLs {
                    try? FileManager.default.removeItem(at: fileURL)
                }
                throw error
            }
        }
        
        if process == .shareExtension, hasPendingUploads, storage.lease.isActive {
            storage.userDefaults.user[.hasRestoreUploadAttachment] = true
        }
        return enqueuedMessages
    }
    
    /// Enqueues the shares staged by the Share Extension while another process owned the runtime.
    /// Safe to repeat after an interruption, since message IDs are decided on staging.
    /// Returns the message IDs of enqueued shares by share ID.
    @discardableResult
    package func enqueuePendingShares() async throws(MessagingEngineError) -> [String: [String]] {
        let accountDirectoryURL = storage.userStore.databaseURL.deletingLastPathComponent()
        let store = PendingShareStore(accountDirectoryURL: accountDirectoryURL)
        guard storage.lease.isActive else {
            throw .lifecycleInterrupted
        }
        let notificationCenter = DarwinNotificationCenter.shared
        let acceptedShares = store.acceptAll()
        for (id, _) in acceptedShares {
            notificationCenter.post(.pendingShare(id: id, status: .accepted))
        }
        var enqueued: [String: [String]] = [:]
        for (id, directoryURL) in acceptedShares {
            guard storage.lease.isActive, !Task.isCancelled else {
                throw .lifecycleInterrupted
            }
            do {
                let share = try store.share(at: directoryURL)
                let conversation = try await storage.userStore.conversations.fetch(id: share.conversationID)
                let security = try await ShareMediaPreparer.resolveOutgoingSecurity(
                    conversation: conversation,
                    recipientID: share.recipientID,
                    userStore: storage.userStore,
                )
                let expireIn: Int64 = if conversation?.status == ConversationStatus.success.rawValue {
                    conversation?.expireIn ?? 0
                } else {
                    0
                }
                for item in share.items {
                    // Never replace the files of a message that may be uploading already.
                    guard try await storage.userStore.messages.fetch(id: item.messageID) == nil else {
                        continue
                    }
                    try store.moveAttachments(of: item, from: directoryURL)
                    _ = try await enqueue(
                        OutgoingMessageRequest(
                            messageID: item.messageID,
                            conversationID: share.conversationID,
                            recipientID: share.recipientID,
                            payload: item.content.payload(security: security),
                            quoteMessageID: nil,
                            expireIn: expireIn,
                        ),
                    )
                }
                store.remove(at: directoryURL)
                notificationCenter.post(.pendingShare(id: id, status: .enqueued))
                enqueued[id] = share.items.map(\.messageID)
                logger.info(category: "PendingShare", message: "Enqueued \(share.items.count) items")
            } catch {
                let mapped = MessagingEngineError.map(error)
                switch mapped {
                case .invalidConversation, .invalidMessage:
                    logger.error(category: "PendingShare", message: "Dropped an invalid share: \(error)")
                    store.reject(id: id)
                    notificationCenter.post(.pendingShare(id: id, status: .rejected))
                default:
                    // Keep it for the next activation.
                    throw mapped
                }
            }
        }
        return enqueued
    }
    
    private func runExtensionOperation<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T,
    ) async throws(MessagingEngineError) -> T {
        guard storage.lease.isActive, activeTeardownTask == nil, !Task.isCancelled else {
            throw .lifecycleInterrupted
        }
        let id = UUID()
        let task = Task {
            try Task.checkCancellation()
            let value = try await operation()
            try Task.checkCancellation()
            return value
        }
        extensionOperations[id] = ({ task.cancel() }, { _ = await task.result })
        defer { extensionOperations.removeValue(forKey: id) }
        do {
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    private func beginStart() -> Task<Void, Never>? {
        if isStarted {
            return activeStartTask?.task
        }
        isStarted = true
        let generation = lifecycleGeneration
        let task = Task { await performStart(generation: generation) }
        activeStartTask = (generation, task)
        return task
    }
    
    private func performStart(generation: UInt64) async {
        defer {
            if activeStartTask?.generation == generation {
                activeStartTask = nil
            }
        }
        let eventStream = await webSocketClient.events()
        guard isStarted, lifecycleGeneration == generation else {
            return
        }
        eventLoopTask = Task { [weak self] in
            for await event in eventStream {
                guard let self else {
                    return
                }
                await self.handleTransportEvent(event, lifecycleGeneration: generation)
            }
        }
        
        await controlSender.start()
        guard isStarted, lifecycleGeneration == generation else {
            return
        }
        if process == .mainApp {
            await receivePipeline?.startContinuousDrain()
            guard isStarted, lifecycleGeneration == generation else {
                return
            }
            if let sendPipeline {
                await jobScheduler.startOutgoingWorker(sendPipeline)
            }
            guard isStarted, lifecycleGeneration == generation else {
                return
            }
            await attachmentPipeline?.start()
            await expiredMessageScheduler?.start()
            guard isStarted, lifecycleGeneration == generation else {
                return
            }
        }
        
        if await webSocketClient.state == .connected {
            guard isStarted, lifecycleGeneration == generation else {
                return
            }
            let currentGen = await webSocketClient.currentConnectionGeneration ?? 0
            handleConnected(connectionGeneration: currentGen, lifecycleGeneration: generation)
        }
    }
    
    private func performTeardown(id teardownID: UUID, pendingStart: Task<Void, Never>?) async {
        defer {
            if activeTeardownTask?.id == teardownID {
                activeTeardownTask = nil
            }
        }
        let operations = Array(extensionOperations.values)
        for operation in operations {
            operation.cancel()
        }
        eventLoopTask?.cancel()
        connectedBootstrapTask?.cancel()
        await pendingStart?.value
        async let stopControl: Void = controlSender.stop()
        async let stopReceiving: Void? = receivePipeline?.stop()
        async let stopSending: Void? = sendPipeline?.stop()
        async let stopAttachments: Void? = attachmentPipeline?.stop()
        async let stopExpired: Void? = expiredMessageScheduler?.stop()
        for operation in operations {
            await operation.wait()
        }
        
        let eventTask = eventLoopTask
        eventLoopTask = nil
        eventTask?.cancel()
        
        let bootstrapTask = connectedBootstrapTask
        connectedBootstrapTask = nil
        bootstrapTask?.cancel()
        
        await eventTask?.value
        await bootstrapTask?.value
        completedBootstrapGeneration = nil
        if !bootstrapWaiters.isEmpty {
            let waiters = Array(bootstrapWaiters.values)
            bootstrapWaiters.removeAll()
            for waiter in waiters {
                waiter.continuation.resume(throwing: MessagingEngineError.lifecycleInterrupted)
            }
        }
        _ = await (stopReceiving, stopSending, stopControl, stopAttachments, stopExpired)
        await conversationSynchronizer.finishSessionTasks()
        
        if process != .mainApp {
            await webSocketClient.stop()
        }
    }
    
    private func prepareExtensionConnection() async throws {
        try Task.checkCancellation()
        guard activeTeardownTask == nil else {
            throw MessagingEngineError.lifecycleInterrupted
        }
        await beginStart()?.value
        try Task.checkCancellation()
        // Concurrent extension operations share the same connection.
        await webSocketClient.start()
        try await webSocketClient.waitUntilConnected()
        try Task.checkCancellation()
    }
    
    private func handleTransportEvent(
        _ event: WebSocketClient.Event,
        lifecycleGeneration expectedGeneration: UInt64,
    ) async {
        guard isStarted, lifecycleGeneration == expectedGeneration else {
            return
        }
        switch event {
        case let .connected(generation):
            handleConnected(
                connectionGeneration: generation,
                lifecycleGeneration: expectedGeneration,
            )
        case .disconnected:
            connectedBootstrapTask?.cancel()
            await eventBus.emit(.connectionStateChanged(.disconnected))
        case let .message(frame):
            // Share Extension runs without ReceivePipeline and must ignore unsolicited inbound frames
            // without sending ACKs so undelivered messages remain pending on the server.
            if let receivePipeline {
                await receivePipeline.ingest(frame)
            }
        case let .fatal(event):
            await eventBus.emit(.fatal(.webSocket(event)))
        }
    }
    
    private func handleConnected(
        connectionGeneration: UInt64,
        lifecycleGeneration expectedGeneration: UInt64,
    ) {
        guard isStarted, lifecycleGeneration == expectedGeneration else {
            return
        }
        let previous = connectedBootstrapTask
        previous?.cancel()
        let eventBus = self.eventBus
        let capabilities = self.capabilities
        let process = self.process
        let stagingStore = self.storage.stagingStore
        let webSocketClient = self.webSocketClient
        let receivePipeline = self.receivePipeline
        let jobScheduler = self.jobScheduler
        let controlSender = self.controlSender
        let logger = self.logger
        
        connectedBootstrapTask = Task {
            await previous?.value
            guard !Task.isCancelled else {
                return
            }
            await eventBus.emit(.connectionStateChanged(.connected))
            guard !Task.isCancelled else {
                return
            }
            // Wake outgoing and control queues immediately so transient LIST_PENDING_MESSAGES
            // retries cannot starve active sends or Signal control traffic on an open socket.
            await jobScheduler.onWebSocketConnected()
            
            guard capabilities.contains(.receive) else {
                return
            }
            if process == .mainApp {
                await controlSender.scheduleStatusRefresh()
                await controlSender.schedulePreKeyRefresh(conversationID: nil)
            }
            var attempt = 0
            listPendingLoop: while !Task.isCancelled {
                guard await webSocketClient.state == .connected else {
                    return
                }
                do {
                    let offset = try await stagingStore.lastCreatedAt()
                    let listMessage = BlazeMessage(
                        id: UUID().uuidString.lowercased(),
                        action: .listPendingMessages,
                        params: BlazeMessageParam(offset: offset),
                    )
                    _ = try await webSocketClient.request(
                        listMessage,
                        timeout: Self.listPendingTimeout,
                    )
                    break listPendingLoop
                } catch let requestError as WebSocketClient.RequestError {
                    switch requestError {
                    case .cancelled, .notConnected, .disconnected:
                        return
                    case let .response(apiError) where apiError == .forbidden
                        || apiError == .invalidRequestBody
                        || apiError == .invalidRequestData:
                        logger.warning(
                            category: "MessagingEngine",
                            message: "LIST_PENDING_MESSAGES rejected by server",
                            metadata: [
                                "generation": "\(connectionGeneration)",
                                "code": "\(apiError.code)",
                            ],
                        )
                        break listPendingLoop
                    default:
                        attempt += 1
                        let multiplier = 1 << min(attempt - 1, 4)
                        let rawDelay = Self.listPendingBaseRetryDelay * multiplier
                        let delay = rawDelay < Self.listPendingMaxRetryDelay
                            ? rawDelay
                            : Self.listPendingMaxRetryDelay
                        logger.warning(
                            category: "MessagingEngine",
                            message: "LIST_PENDING_MESSAGES failed; retrying on open connection",
                            metadata: [
                                "generation": "\(connectionGeneration)",
                                "attempt": "\(attempt)",
                                "error": "\(requestError)",
                            ],
                        )
                        do {
                            try await Task.sleep(for: delay)
                        } catch {
                            return
                        }
                        continue listPendingLoop
                    }
                } catch {
                    if MessagingEngineError.isLifecycleInterruption(error) {
                        return
                    }
                    attempt += 1
                    let multiplier = 1 << min(attempt - 1, 4)
                    let rawDelay = Self.listPendingBaseRetryDelay * multiplier
                    let delay = rawDelay < Self.listPendingMaxRetryDelay
                        ? rawDelay
                        : Self.listPendingMaxRetryDelay
                    logger.warning(
                        category: "MessagingEngine",
                        message: "LIST_PENDING_MESSAGES failed; retrying on open connection",
                        metadata: [
                            "generation": "\(connectionGeneration)",
                            "attempt": "\(attempt)",
                            "error": "\(error)",
                        ],
                    )
                    do {
                        try await Task.sleep(for: delay)
                    } catch {
                        return
                    }
                }
            }
            guard !Task.isCancelled else {
                return
            }
            await self.markBootstrapCompleted(
                connectionGeneration: connectionGeneration,
                lifecycleGeneration: expectedGeneration,
            )
            await receivePipeline?.wakeDrain()
        }
    }
    
    func markBootstrapCompleted(
        connectionGeneration: UInt64,
        lifecycleGeneration expectedGeneration: UInt64,
    ) {
        guard isStarted, lifecycleGeneration == expectedGeneration else {
            return
        }
        if let existing = completedBootstrapGeneration {
            completedBootstrapGeneration = max(existing, connectionGeneration)
        } else {
            completedBootstrapGeneration = connectionGeneration
        }
        let matchingIDs = bootstrapWaiters.compactMap { id, waiter in
            connectionGeneration >= waiter.minGeneration ? id : nil
        }
        for id in matchingIDs {
            if let waiter = bootstrapWaiters.removeValue(forKey: id) {
                waiter.continuation.resume()
            }
        }
    }
    
    func waitForBootstrap(minGeneration: UInt64) async throws {
        if let completed = completedBootstrapGeneration, completed >= minGeneration {
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let completed = self.completedBootstrapGeneration, completed >= minGeneration {
                    continuation.resume()
                    return
                }
                if !self.isStarted || !self.storage.lease.isActive {
                    continuation.resume(throwing: MessagingEngineError.lifecycleInterrupted)
                    return
                }
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.bootstrapWaiters[waiterID] = (minGeneration, continuation)
            }
        } onCancel: {
            Task { [weak self] in
                await self?.cancelBootstrapWaiter(id: waiterID)
            }
        }
    }
    
    private func cancelBootstrapWaiter(id: UUID) {
        guard let waiter = bootstrapWaiters.removeValue(forKey: id) else {
            return
        }
        waiter.continuation.resume(throwing: CancellationError())
    }
    
}
