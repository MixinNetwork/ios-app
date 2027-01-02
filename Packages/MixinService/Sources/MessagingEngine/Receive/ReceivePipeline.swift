import Foundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

actor ReceivePipeline {
    
    private struct CatchUpRequest {
        let targetMessageID: String
        let targetCreatedAt: String
    }
    
    private static let systemUserID = "00000000-0000-0000-0000-000000000000"
    
    static let drainBatchSize = 50
    static let syncProgressThreshold = 500
    
    private let account: MessagingAccountContext
    private let lease: ExclusiveLease
    private let userStore: UserStore
    private let signalStore: SignalStore
    private let stagingStore: StagingStore
    private let conversationSynchronizer: ConversationSynchronizer
    private let messageStatusSynchronizer: MessageStatusSynchronizer
    private let jobScheduler: JobScheduler
    private let attachmentPipeline: AttachmentTransferPipeline?
    private let expiredMessageScheduler: ExpiredMessageScheduler?
    private let signalHandler: SignalIncomingHandler
    private let categoryRegistry: IncomingCategoryRegistry
    private let eventBus: MessagingEventBus
    private let logger: MixinLogger
    private let reporter: MixinErrorReporter
    
    private var isContinuousDrainEnabled = false
    private var lifecycleGeneration: UInt64 = 0
    private var activeConsumerID: UUID?
    private var consumerTask: Task<Void, Never>?
    private var cancellingConsumerTask: Task<Void, Never>?
    private var drainWakeContinuation: CheckedContinuation<Void, Never>?
    private var hasPendingDrainWake = false
    private var stagingGeneration: UInt64 = 0
    private var pendingStagingWatchers: [String: Set<UUID>] = [:]
    private var stagingWaiters: [String: [UUID: CheckedContinuation<Void, Never>]] = [:]
    private var activeCatchUpRequests: [UUID: CatchUpRequest] = [:]
    private var pendingCatchUpWatchers: [String: Set<UUID>] = [:]
    private var catchUpWaiters: [String: [UUID: CheckedContinuation<Void, Never>]] = [:]
    
    init(
        account: MessagingAccountContext,
        sessionPrivateKey: Ed25519PrivateKey,
        lease: ExclusiveLease,
        userStore: UserStore,
        signalStore: SignalStore,
        stagingStore: StagingStore,
        userDefaults: AccountUserDefaults,
        signalEngine: SignalProtocolEngine,
        conversationSynchronizer: ConversationSynchronizer,
        cryptoGate: ConversationCryptoGate,
        messageStatusSynchronizer: MessageStatusSynchronizer,
        controlSender: ControlMessageSender,
        jobScheduler: JobScheduler,
        attachmentPipeline: AttachmentTransferPipeline?,
        expiredMessageScheduler: ExpiredMessageScheduler?,
        eventBus: MessagingEventBus,
        logger: MixinLogger,
        reporter: MixinErrorReporter,
    ) {
        self.account = account
        self.lease = lease
        self.userStore = userStore
        self.signalStore = signalStore
        self.stagingStore = stagingStore
        self.conversationSynchronizer = conversationSynchronizer
        self.messageStatusSynchronizer = messageStatusSynchronizer
        self.jobScheduler = jobScheduler
        self.attachmentPipeline = attachmentPipeline
        self.expiredMessageScheduler = expiredMessageScheduler
        self.signalHandler = SignalIncomingHandler(
            userStore: userStore,
            signalStore: signalStore,
            signalEngine: signalEngine,
            conversationSynchronizer: conversationSynchronizer,
            controlSender: controlSender,
            jobScheduler: jobScheduler,
            logger: logger,
        )
        self.categoryRegistry = IncomingCategoryRegistry(
            handlers: [
                PlainContentIncomingHandler(
                    userStore: userStore,
                    conversationSynchronizer: conversationSynchronizer,
                    logger: logger,
                ),
                EncryptedIncomingHandler(
                    sessionPrivateKey: sessionPrivateKey,
                    userStore: userStore,
                    conversationSynchronizer: conversationSynchronizer,
                    logger: logger,
                ),
                AppMessageIncomingHandler(
                    conversationSynchronizer: conversationSynchronizer,
                    logger: logger,
                ),
                PlainJSONControlIncomingHandler(
                    userStore: userStore,
                    signalStore: signalStore,
                    signalEngine: signalEngine,
                    logger: logger,
                ),
                SystemConversationIncomingHandler(
                    userStore: userStore,
                    signalEngine: signalEngine,
                    conversationSynchronizer: conversationSynchronizer,
                    cryptoGate: cryptoGate,
                    jobScheduler: jobScheduler,
                    logger: logger,
                ),
                SystemAccountSnapshotIncomingHandler(
                    conversationSynchronizer: conversationSynchronizer,
                    logger: logger,
                ),
                SystemSafeSnapshotIncomingHandler(
                    conversationSynchronizer: conversationSynchronizer,
                    jobScheduler: jobScheduler,
                    logger: logger,
                ),
                SystemUserIncomingHandler(
                    conversationSynchronizer: conversationSynchronizer,
                    logger: logger,
                ),
                SystemCircleIncomingHandler(
                    userStore: userStore,
                    conversationSynchronizer: conversationSynchronizer,
                    logger: logger,
                ),
                SystemSessionIncomingHandler(
                    signalEngine: signalEngine,
                    userDefaults: userDefaults,
                    jobScheduler: jobScheduler,
                    logger: logger,
                ),
                MessageRecallIncomingHandler(
                    userStore: userStore,
                    userDefaults: userDefaults,
                    conversationSynchronizer: conversationSynchronizer,
                    jobScheduler: jobScheduler,
                    attachmentPipeline: attachmentPipeline,
                    logger: logger,
                ),
                MessagePinIncomingHandler(
                    userStore: userStore,
                    userDefaults: userDefaults,
                    jobScheduler: jobScheduler,
                    logger: logger,
                ),
                CallIncomingHandler(process: lease.profile),
            ],
        )
        self.eventBus = eventBus
        self.logger = logger
        self.reporter = reporter
    }
    
    deinit {
        consumerTask?.cancel()
        drainWakeContinuation?.resume()
        for waiters in stagingWaiters.values {
            for waiter in waiters.values {
                waiter.resume()
            }
        }
        for waiters in catchUpWaiters.values {
            for waiter in waiters.values {
                waiter.resume()
            }
        }
    }
    
    func startContinuousDrain() async {
        isContinuousDrainEnabled = true
        await conversationSynchronizer.startIncomingRecovery()
        ensureConsumerRunning()
        signalDrain()
    }
    
    func stop() async {
        lifecycleGeneration &+= 1
        isContinuousDrainEnabled = false
        activeCatchUpRequests.removeAll()
        let current = consumerTask
        let cancelling = cancellingConsumerTask
        activeConsumerID = nil
        consumerTask = nil
        cancellingConsumerTask = nil
        current?.cancel()
        cancelling?.cancel()
        signalDrain()
        pendingStagingWatchers.removeAll()
        let currentStagingWaiters = stagingWaiters
        stagingWaiters.removeAll()
        for waiters in currentStagingWaiters.values {
            for waiter in waiters.values {
                waiter.resume()
            }
        }
        resumeAllCatchUpWaiters()
        await conversationSynchronizer.stopIncomingRecovery()
        await cancelling?.value
        await current?.value
    }
    
    func wakeDrain() {
        if isContinuousDrainEnabled || !activeCatchUpRequests.isEmpty {
            ensureConsumerRunning()
        }
        signalDrain()
    }
    
    func currentStagingGeneration() -> UInt64 {
        stagingGeneration
    }
    
    func drainPendingCallSignals(
        callTimeout: TimeInterval,
        now: Date,
    ) async throws(MessagingEngineError) -> [IncomingCallSignal] {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        var deliveredSignals: [IncomingCallSignal] = []
        do {
            while true {
                try Task.checkCancellation()
                guard lease.isActive else {
                    throw MessagingEngineError.lifecycleInterrupted
                }
                let jobs = try await userStore.jobs.fetchPendingCallJobs(limit: Self.drainBatchSize)
                guard !jobs.isEmpty else {
                    return deliveredSignals
                }
                for job in jobs {
                    try Task.checkCancellation()
                    guard lease.isActive else {
                        throw MessagingEngineError.lifecycleInterrupted
                    }
                    guard let rawData = job.blazeMessageData,
                          let data = try? JSONDecoder.default.decode(BlazeMessageData.self, from: rawData),
                          let category = MessageCategory(rawValue: data.category),
                          category.isCall
                    else {
                        try await userStore.jobs.delete(id: job.jobID)
                        continue
                    }
                    
                    let isOffer = category == .webRTCAudioOffer
                    let offerCreatedAt = Date(rfc3339: data.createdAt)
                    let isTimedOut = isOffer
                        && offerCreatedAt.map({ abs(now.timeIntervalSince($0)) >= callTimeout }) ?? true
                    
                    if isOffer && isTimedOut {
                        let createdAt = offerCreatedAt == nil
                            ? now.rfc3339String()
                            : data.createdAt
                        let missedCall = Message(
                            messageID: data.messageID,
                            conversationID: data.conversationID,
                            userID: data.userID,
                            category: MessageCategory.webRTCAudioCancel.rawValue,
                            content: nil,
                            mediaURL: nil,
                            mediaMimeType: nil,
                            mediaSize: nil,
                            mediaDuration: 0,
                            mediaWidth: nil,
                            mediaHeight: nil,
                            mediaHash: nil,
                            mediaKey: nil,
                            mediaDigest: nil,
                            mediaStatus: nil,
                            mediaWaveform: nil,
                            thumbImage: nil,
                            thumbURL: nil,
                            status: MessageStatus.delivered.rawValue,
                            action: nil,
                            participantID: nil,
                            snapshotID: nil,
                            name: nil,
                            stickerID: nil,
                            sharedUserID: nil,
                            quoteMessageID: nil,
                            quoteContent: nil,
                            createdAt: createdAt,
                            albumID: nil,
                            caption: nil,
                        )
                        let resolution = try await userStore.completePendingWebRTCJob(
                            jobID: job.jobID,
                            checkExistingMessageID: nil,
                            missedCallMessage: missedCall,
                            accountUserID: account.userID,
                        )
                        if resolution == .insertedMissedCall {
                            await eventBus.emit(
                                .messageInserted(
                                    messageID: missedCall.messageID,
                                    conversationID: missedCall.conversationID,
                                    origin: .blaze(
                                        source: data.source,
                                        silentNotification: data.silentNotification,
                                    ),
                                ),
                            )
                        }
                    } else {
                        let resolution = try await userStore.completePendingWebRTCJob(
                            jobID: job.jobID,
                            checkExistingMessageID: isOffer ? data.messageID : nil,
                            missedCallMessage: nil,
                            accountUserID: account.userID,
                        )
                        if resolution == .readyForDelivery {
                            let signal = IncomingCallSignal(
                                blazeData: data,
                                category: category,
                                fromPendingHandoff: true,
                            )
                            deliveredSignals.append(signal)
                            await eventBus.emit(.callSignalReceived(signal))
                        }
                    }
                }
            }
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func ingest(_ frame: BlazeMessage) async {
        guard lease.isActive else {
            return
        }
        do {
            guard case let .message(data) = frame.data else {
                if frame.isReceiveMessageAction {
                    throw BlazeFramingError.decodingFailed
                }
                return
            }
            switch frame.action {
            case BlazeMessage.Action.acknowledgeMessageReceipt.rawValue:
                try await messageStatusSynchronizer.applyReceipt(data)
                
            case BlazeMessage.Action.createMessage.rawValue,
                 BlazeMessage.Action.createCall.rawValue,
                 BlazeMessage.Action.createKraken.rawValue:
                if data.userID == account.userID, data.category.isEmpty
                {
                    let didUpdateStatus = try await userStore.messages.updateStatus(
                        id: data.messageID,
                        status: data.status,
                        accountUserID: account.userID,
                    )
                    if didUpdateStatus, let parsedStatus = MessageStatus(rawValue: data.status) {
                        await eventBus.emit(
                            .messageStatusUpdated(
                                messageID: data.messageID,
                                status: parsedStatus,
                            ),
                        )
                    }
                    if data.status == MessageStatus.sent.rawValue {
                        await expiredMessageScheduler?.scheduleCheck()
                    }
                    return
                }
                let encoded = try JSONEncoder.default.encode(data)
                let staged = StagedMessage(
                    messageID: data.messageID,
                    payload: encoded,
                    createdAt: data.createdAt,
                )
                try await stagingStore.save(staged)
                stagingGeneration &+= 1
                if isContinuousDrainEnabled || !activeCatchUpRequests.isEmpty {
                    ensureConsumerRunning()
                }
                signalDrain()
                pendingStagingWatchers.removeValue(forKey: data.messageID)
                if let waiters = stagingWaiters.removeValue(forKey: data.messageID) {
                    for waiter in waiters.values {
                        waiter.resume()
                    }
                }
                
            default:
                if !data.messageID.isEmpty {
                    logger.debug(
                        category: "ReceivePipeline",
                        message: "ACKing unknown inbound Blaze action",
                        metadata: [
                            "action": frame.action,
                            "messageID": data.messageID,
                        ],
                    )
                    try await jobScheduler.submitAcknowledgement(messageID: data.messageID, status: .read)
                }
            }
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                return
            }
            logger.error(
                category: "ReceivePipeline",
                message: "Failed to ingest inbound Blaze frame",
                metadata: [
                    "action": frame.action,
                    "error": "\(error)",
                ],
            )
        }
    }
    
    /// Notification Service Extension catch-up mode: waits for `messageID` to arrive in `StagingStore`
    /// and drives the single staging consumer strictly in order up to the latest active target's
    /// `createdAt` until `messageID` is persisted or `deadline` expires. Concurrent calls share the
    /// single consumer and wake only when their own `messageID` is staged or processed.
    func processUntilMessage(
        messageID: String,
        deadline: ContinuousClock.Instant,
    ) async throws(MessagingEngineError) -> Message? {
        let clock = ContinuousClock()
        let expectedGeneration = lifecycleGeneration
        do {
            let stagingWatcherID = UUID()
            defer {
                if var watchers = pendingStagingWatchers[messageID] {
                    watchers.remove(stagingWatcherID)
                    pendingStagingWatchers[messageID] = watchers.isEmpty ? nil : watchers
                }
            }
            var targetStaged: StagedMessage?
            while targetStaged == nil {
                try Task.checkCancellation()
                guard lease.isActive, lifecycleGeneration == expectedGeneration else {
                    throw MessagingEngineError.lifecycleInterrupted
                }
                pendingStagingWatchers[messageID, default: []].insert(stagingWatcherID)
                if let found = try await stagingStore.fetch(messageID: messageID) {
                    targetStaged = found
                    break
                }
                if try await userStore.messageHistory.messageHistoryExists(messageID: messageID) {
                    return nil
                }
                if let existing = try await userStore.messages.fetch(id: messageID) {
                    return existing
                }
                guard lease.isActive, lifecycleGeneration == expectedGeneration else {
                    throw MessagingEngineError.lifecycleInterrupted
                }
                let remaining = clock.now.duration(to: deadline)
                guard remaining > .zero else {
                    return nil
                }
                if pendingStagingWatchers[messageID]?.contains(stagingWatcherID) == true {
                    let waiterID = UUID()
                    let timeoutTask = Task { [weak self] in
                        try? await Task.sleep(for: remaining)
                        await self?.resumeStagingWaiter(id: waiterID, messageID: messageID)
                    }
                    await withTaskCancellationHandler {
                        await withCheckedContinuation { continuation in
                            if Task.isCancelled
                                || lifecycleGeneration != expectedGeneration
                                || pendingStagingWatchers[messageID]?.contains(stagingWatcherID) != true
                            {
                                continuation.resume()
                                return
                            }
                            stagingWaiters[messageID, default: [:]][waiterID] = continuation
                        }
                    } onCancel: {
                        Task {
                            await self.resumeStagingWaiter(id: waiterID, messageID: messageID)
                        }
                    }
                    timeoutTask.cancel()
                }
            }
            
            guard lease.isActive, lifecycleGeneration == expectedGeneration else {
                throw MessagingEngineError.lifecycleInterrupted
            }
            guard let targetStaged else {
                return nil
            }
            
            let requestID = UUID()
            activeCatchUpRequests[requestID] = CatchUpRequest(
                targetMessageID: messageID,
                targetCreatedAt: targetStaged.createdAt,
            )
            let catchUpWatcherID = UUID()
            defer {
                removeCatchUpRequest(id: requestID)
                if var watchers = pendingCatchUpWatchers[messageID] {
                    watchers.remove(catchUpWatcherID)
                    pendingCatchUpWatchers[messageID] = watchers.isEmpty ? nil : watchers
                }
            }
            ensureConsumerRunning()
            signalDrain()
            
            while clock.now < deadline {
                try Task.checkCancellation()
                guard lease.isActive, lifecycleGeneration == expectedGeneration else {
                    throw MessagingEngineError.lifecycleInterrupted
                }
                pendingCatchUpWatchers[messageID, default: []].insert(catchUpWatcherID)
                if try await userStore.messageHistory.messageHistoryExists(messageID: messageID) {
                    return nil
                }
                if try await stagingStore.fetch(messageID: messageID) == nil {
                    return try await userStore.messages.fetch(id: messageID)
                }
                if let existing = try await userStore.messages.fetch(id: messageID),
                   existing.status != MessageStatus.failed.rawValue
                {
                    return existing
                }
                guard lease.isActive, lifecycleGeneration == expectedGeneration else {
                    throw MessagingEngineError.lifecycleInterrupted
                }
                ensureConsumerRunning()
                let remaining = clock.now.duration(to: deadline)
                guard remaining > .zero else {
                    break
                }
                if pendingCatchUpWatchers[messageID]?.contains(catchUpWatcherID) == true {
                    let waiterID = UUID()
                    let timeoutTask = Task { [weak self] in
                        try? await Task.sleep(for: remaining)
                        await self?.resumeCatchUpWaiter(id: waiterID, messageID: messageID)
                    }
                    await withTaskCancellationHandler {
                        await withCheckedContinuation { continuation in
                            if Task.isCancelled
                                || lifecycleGeneration != expectedGeneration
                                || pendingCatchUpWatchers[messageID]?.contains(catchUpWatcherID) != true
                            {
                                continuation.resume()
                                return
                            }
                            catchUpWaiters[messageID, default: [:]][waiterID] = continuation
                        }
                    } onCancel: {
                        Task {
                            await self.resumeCatchUpWaiter(id: waiterID, messageID: messageID)
                        }
                    }
                    timeoutTask.cancel()
                }
            }
            guard lease.isActive, lifecycleGeneration == expectedGeneration else {
                throw MessagingEngineError.lifecycleInterrupted
            }
            return try await userStore.messages.fetch(id: messageID)
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    private func ensureConsumerRunning() {
        guard consumerTask == nil else {
            return
        }
        let id = UUID()
        let prior = cancellingConsumerTask
        activeConsumerID = id
        consumerTask = Task { [weak self] in
            await prior?.value
            await self?.runConsumerLoop(id: id)
        }
    }
    
    private func removeCatchUpRequest(id: UUID) {
        guard activeCatchUpRequests.removeValue(forKey: id) != nil else {
            return
        }
        if activeCatchUpRequests.isEmpty && !isContinuousDrainEnabled {
            let task = consumerTask
            activeConsumerID = nil
            consumerTask = nil
            if let task {
                cancellingConsumerTask = task
                task.cancel()
            }
            signalDrain()
        }
    }
    
    private func runConsumerLoop(id: UUID) async {
        defer {
            if activeConsumerID == id {
                activeConsumerID = nil
                consumerTask = nil
            }
            resumeAllCatchUpWaiters()
        }
        var reportingProgress = false
        while !Task.isCancelled {
            guard lease.isActive else {
                return
            }
            let continuous = isContinuousDrainEnabled
            let maxTargetCreatedAt = activeCatchUpRequests.values.map(\.targetCreatedAt).max()
            guard continuous || maxTargetCreatedAt != nil else {
                return
            }
            
            do {
                let batch: [StagedMessage]
                if continuous {
                    batch = try await stagingStore.fetchBatch(limit: Self.drainBatchSize)
                } else if let maxTargetCreatedAt {
                    batch = try await stagingStore.fetchBatch(
                        upToCreatedAt: maxTargetCreatedAt,
                        limit: Self.drainBatchSize,
                    )
                } else {
                    return
                }
                
                guard !batch.isEmpty else {
                    resumeAllCatchUpWaiters()
                    if isContinuousDrainEnabled {
                        if reportingProgress {
                            reportingProgress = false
                            await eventBus.emit(.syncProgress(remainingCount: 0))
                        }
                        await waitForDrainWake()
                        continue
                    } else {
                        return
                    }
                }
                
                if continuous {
                    let totalRemaining = try await stagingStore.count()
                    if reportingProgress || totalRemaining > Self.syncProgressThreshold {
                        reportingProgress = true
                        await eventBus.emit(.syncProgress(remainingCount: totalRemaining))
                    }
                }
                
                for staged in batch {
                    try Task.checkCancellation()
                    guard lease.isActive else {
                        return
                    }
                    if !isContinuousDrainEnabled {
                        guard let currentMaxTarget = activeCatchUpRequests.values.map(\.targetCreatedAt).max(),
                              staged.createdAt <= currentMaxTarget
                        else {
                            break
                        }
                    }
                    try await processStagedMessage(staged)
                    activeCatchUpRequests = activeCatchUpRequests.filter { $0.value.targetMessageID != staged.messageID }
                    pendingCatchUpWatchers.removeValue(forKey: staged.messageID)
                    if let waiters = catchUpWaiters.removeValue(forKey: staged.messageID) {
                        for waiter in waiters.values {
                            waiter.resume()
                        }
                    }
                }
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    return
                }
                logger.error(
                    category: "ReceivePipeline",
                    message: "Staging drain batch failed",
                    metadata: ["error": "\(error)"],
                )
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }
    
    private func processStagedMessage(_ staged: StagedMessage) async throws {
        let blazeData: BlazeMessageData
        do {
            blazeData = try JSONDecoder.default.decode(BlazeMessageData.self, from: staged.payload)
        } catch {
            reporter.report(error: error)
            logger.error(
                category: "ReceivePipeline",
                message: "Dropping undecodable staged message",
                metadata: [
                    "messageID": staged.messageID,
                    "error": "\(error)",
                ],
            )
            try await stagingStore.delete(messageID: staged.messageID)
            return
        }
        do {
            try await process(blazeData)
        } catch {
            guard lease.isActive, MessagingEngineError.isSpecificToMessage(error) else {
                throw error
            }
            // Same as Android: show a message that can't be processed as UNKNOWN instead of holding back the
            // ones behind it. If that can't be saved either, the consumer retries in place.
            let precheck = try await userStore.precheckIncomingMessage(
                messageID: blazeData.messageID,
                conversationID: blazeData.conversationID,
                userID: blazeData.userID,
                sessionID: blazeData.sessionID,
                shouldCheckParticipantSession: false,
            )
            guard !precheck.isDuplicate else {
                // It's saved already, and only the cleanup is left for the next attempt.
                throw error
            }
            let context = IncomingMessageContext(
                blazeData: blazeData,
                account: account,
                needsConversationSync: false,
                shouldEnsureParticipantSession: false,
            )
            let isSignalControl = blazeData.category == MessageCategory.signalKey.rawValue
                || blazeData.category.hasPrefix("SIGNAL_") && SignalProtocolEngine.peekResendMessageID(from: blazeData.dataBase64) != nil
            let isCall = MessageCategory(rawValue: blazeData.category)?.isCall ?? false
            let isUserConversation = blazeData.conversationID != Self.systemUserID && blazeData.conversationID != account.userID
            let outcome: IncomingHandleOutcome
            if isSignalControl {
                outcome = try await signalHandler.handleDecryptionFailure(error: error, context: context)
            } else if isCall || !isUserConversation {
                // These have no place in a chat.
                outcome = IncomingHandleOutcome(
                    transaction: IncomingHandleOutcome.emptyTransaction(
                        participantSessionToEnsure: nil,
                        historyMessageID: blazeData.messageID,
                        ackMessageID: blazeData.messageID,
                        ackStatus: .delivered,
                    ),
                    events: [],
                )
            } else {
                outcome = makeUnknownOutcome(context: context)
            }
            try await commit(outcome, of: blazeData)
            reporter.report(error: error)
            logger.error(
                category: "ReceivePipeline",
                message: "Failed to process message",
                metadata: [
                    "category": blazeData.category,
                    "messageID": blazeData.messageID,
                    "error": "\(error)",
                ],
            )
        }
    }
    
    private func makeUnknownOutcome(context: IncomingMessageContext) -> IncomingHandleOutcome {
        let unknown = IncomingContentMessageBuilder.makeUnknownMessage(
            context: context,
            targetMessageID: context.blazeData.messageID,
            senderID: context.blazeData.senderID,
        )
        return IncomingContentMessageBuilder.makeOutcome(
            context: context,
            result: .message(unknown, transcriptMessages: [], mentions: nil, postCommitSyncs: []),
        )
    }
    
    private func process(_ blazeData: BlazeMessageData) async throws {
        let isSignal = blazeData.category.hasPrefix("SIGNAL_")
        let isUserConversation = blazeData.conversationID != Self.systemUserID
            && blazeData.conversationID != account.userID
        let checkSession = isUserConversation && blazeData.userID != Self.systemUserID && !blazeData.sessionID.isEmpty
        let precheck = try await userStore.precheckIncomingMessage(
            messageID: blazeData.messageID,
            conversationID: blazeData.conversationID,
            userID: blazeData.userID,
            sessionID: blazeData.sessionID,
            shouldCheckParticipantSession: checkSession,
        )
        if precheck.isDuplicate {
            let isResend = isSignal && SignalProtocolEngine.peekResendMessageID(from: blazeData.dataBase64) != nil
            let ackStatus: MessageStatus = isResend ? .read : MessageCategory.defaultIncomingAckStatus(for: blazeData.category)
            try await jobScheduler.submitAcknowledgement(messageID: blazeData.messageID, status: ackStatus)
            if blazeData.category == MessageCategory.signalKey.rawValue {
                // A restart after the history commit can leave the receipt and staged envelope here.
                // History already covers this message ID, so cleanup can resume without decryption.
                try await signalStore.clearPendingSenderKeyReceipt(
                    groupID: blazeData.conversationID,
                    messageID: blazeData.messageID,
                )
            }
            try await stagingStore.delete(messageID: blazeData.messageID)
            return
        }
        
        var needsConversationSync = false
        let shouldEagerlySyncConversation = isUserConversation
            && blazeData.category != MessageCategory.systemUser.rawValue
            && blazeData.category != MessageCategory.systemConversation.rawValue
        if shouldEagerlySyncConversation {
            let conversation = try await conversationSynchronizer.ensureConversationExistsForIncoming(
                conversationID: blazeData.conversationID,
                senderID: blazeData.userID,
                createdAt: blazeData.createdAt,
                isRejoining: false,
            )
            needsConversationSync = conversation?.status == ConversationStatus.start.rawValue
            do {
                try await conversationSynchronizer.syncUsersIfNeeded(ids: [blazeData.senderID])
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    throw error
                }
                logger.warning(
                    category: "ReceivePipeline",
                    message: "Failed to sync sender user; proceeding with message",
                    metadata: [
                        "userID": blazeData.senderID,
                        "error": "\(error)",
                    ],
                )
            }
        }
        
        let context = IncomingMessageContext(
            blazeData: blazeData,
            account: account,
            needsConversationSync: needsConversationSync,
            shouldEnsureParticipantSession: !precheck.hasParticipantSession,
        )
        
        let outcome: IncomingHandleOutcome
        if isUserConversation, !MessageCategory.isLegalIncoming(blazeData.category) {
            // Tell the user to upgrade instead of losing a message that only newer versions can read.
            logger.warning(
                category: "ReceivePipeline",
                message: "Preserving message with unknown category as UNKNOWN",
                metadata: [
                    "category": blazeData.category,
                    "messageID": blazeData.messageID,
                ],
            )
            outcome = makeUnknownOutcome(context: context)
        } else if isSignal {
            outcome = try await signalHandler.handle(context: context)
        } else if let handler = categoryRegistry.handler(for: blazeData.category) {
            outcome = try await handler.handle(context: context)
        } else {
            let ackStatus = MessageCategory.defaultIncomingAckStatus(for: blazeData.category)
            logger.debug(
                category: "ReceivePipeline",
                message: "Dropping unimplemented message category",
                metadata: [
                    "category": blazeData.category,
                    "messageID": blazeData.messageID,
                    "ackStatus": ackStatus.rawValue,
                ],
            )
            let transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: nil,
                ackMessageID: blazeData.messageID,
                ackStatus: ackStatus,
            )
            outcome = IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
        
        try await commit(outcome, of: blazeData)
    }
    
    private func commit(_ outcome: IncomingHandleOutcome, of blazeData: BlazeMessageData) async throws {
        var events = outcome.events
        var didCommitMessage = true
        if let transaction = outcome.transaction {
            let saved = try await jobScheduler.submit(transaction)
            if transaction.message != nil && !saved {
                didCommitMessage = false
                events.removeAll { event in
                    switch event {
                    case .conversationExpireInChanged, .legacySnapshotReceived:
                        // Their records are saved even if the message has already expired.
                        false
                    default:
                        true
                    }
                }
            }
        }
        if blazeData.category == MessageCategory.signalKey.rawValue {
            // History can now handle a replay. Clear the receipt before deleting the staged
            // envelope so an interruption during cleanup leaves a row for the consumer to revisit.
            try await signalStore.clearPendingSenderKeyReceipt(
                groupID: blazeData.conversationID,
                messageID: blazeData.messageID,
            )
        }
        try await stagingStore.delete(messageID: blazeData.messageID)
        
        if didCommitMessage {
            for action in outcome.postCommitActions {
                switch action {
                case let .syncUsers(userIDs):
                    await conversationSynchronizer.scheduleRefreshUsers(ids: userIDs)
                case let .syncStickers(stickerIDs):
                    for stickerID in stickerIDs {
                        await conversationSynchronizer.scheduleRefreshSticker(stickerID: stickerID)
                    }
                case let .autoDownloadAudio(messageID):
                    await attachmentPipeline?.scheduleAutoDownloadAudio(messageID: messageID)
                case .checkExpiredMessages:
                    await expiredMessageScheduler?.scheduleCheck()
                }
            }
        }
        
        for event in events {
            await eventBus.emit(event)
        }
    }
    
    private func signalDrain() {
        if let continuation = drainWakeContinuation {
            drainWakeContinuation = nil
            continuation.resume()
        } else {
            hasPendingDrainWake = true
        }
    }
    
    private func waitForDrainWake() async {
        guard isContinuousDrainEnabled && !Task.isCancelled else {
            return
        }
        if hasPendingDrainWake {
            hasPendingDrainWake = false
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if !isContinuousDrainEnabled || Task.isCancelled || hasPendingDrainWake {
                    hasPendingDrainWake = false
                    continuation.resume()
                    return
                }
                drainWakeContinuation = continuation
            }
        } onCancel: {
            Task {
                await self.signalDrain()
            }
        }
    }
    
    private func resumeStagingWaiter(id: UUID, messageID: String) {
        guard var waiters = stagingWaiters[messageID],
              let continuation = waiters.removeValue(forKey: id)
        else {
            return
        }
        stagingWaiters[messageID] = waiters.isEmpty ? nil : waiters
        continuation.resume()
    }
    
    private func resumeCatchUpWaiter(id: UUID, messageID: String) {
        guard var waiters = catchUpWaiters[messageID],
              let continuation = waiters.removeValue(forKey: id)
        else {
            return
        }
        catchUpWaiters[messageID] = waiters.isEmpty ? nil : waiters
        continuation.resume()
    }
    
    private func resumeAllCatchUpWaiters() {
        pendingCatchUpWatchers.removeAll()
        let currentWaiters = catchUpWaiters
        catchUpWaiters.removeAll()
        for waiters in currentWaiters.values {
            for waiter in waiters.values {
                waiter.resume()
            }
        }
    }
    
}
