import Foundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

actor SignalControlChannel {
    
    private static let rpcTimeout: Duration = .seconds(10)
    private static let baseRetryDelay: Duration = .milliseconds(500)
    private static let maxRetryDelay: Duration = .seconds(15)
    private static let maxFailedMessagesPerResendRequest = 100
    
    private let process: ProcessProfile
    private let userStore: UserStore
    private let signalStore: SignalStore
    private let webSocketClient: WebSocketClient
    private let conversationSynchronizer: ConversationSynchronizer
    private let signalCoordinator: SignalSessionCoordinator
    private let eventBus: MessagingEventBus
    private let logger: MixinLogger
    
    private var worker: (task: Task<Void, Never>, wake: AsyncStream<Void>.Continuation)?
    private var retries: [String: (after: ContinuousClock.Instant, delay: Duration)] = [:]
    
    init(
        process: ProcessProfile,
        userStore: UserStore,
        signalStore: SignalStore,
        webSocketClient: WebSocketClient,
        conversationSynchronizer: ConversationSynchronizer,
        signalCoordinator: SignalSessionCoordinator,
        eventBus: MessagingEventBus,
        logger: MixinLogger,
    ) {
        self.process = process
        self.userStore = userStore
        self.signalStore = signalStore
        self.webSocketClient = webSocketClient
        self.conversationSynchronizer = conversationSynchronizer
        self.signalCoordinator = signalCoordinator
        self.eventBus = eventBus
        self.logger = logger
    }
    
    deinit {
        worker?.task.cancel()
    }
    
    func start(scheduler: JobScheduler) {
        guard worker == nil else {
            return
        }
        let actions: [String]
        switch process {
        case .app:
            actions = [
                Job.Action.requestResendKey.rawValue,
                Job.Action.requestResendMessages.rawValue,
                Job.Action.resendKey.rawValue,
                Job.Action.sendNoKey.rawValue,
                Job.Action.refreshSession.rawValue,
            ]
        case .notificationServiceExtension:
            actions = [Job.Action.requestResendKey.rawValue, Job.Action.requestResendMessages.rawValue]
        case .shareExtension:
            return
        }
        
        retries.removeAll()
        let (wakes, wake) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task { [weak self, weak scheduler] in
            var iterator = wakes.makeAsyncIterator()
            var retryDelay = Self.baseRetryDelay
            while !Task.isCancelled {
                let step: DrainStep
                if let self, let scheduler {
                    step = await self.processNextJob(actions: actions, scheduler: scheduler)
                } else {
                    return
                }
                switch step {
                case .processed:
                    retryDelay = Self.baseRetryDelay
                case .empty, .waitReconnect:
                    retryDelay = Self.baseRetryDelay
                    _ = await iterator.next()
                case .retryLater:
                    let delay = retryDelay
                    let timer = Task {
                        try await Task.sleep(for: delay)
                        wake.yield(())
                    }
                    _ = await iterator.next()
                    timer.cancel()
                    retryDelay = min(delay * 2, Self.maxRetryDelay)
                case .stopLoop:
                    return
                }
            }
        }
        worker = (task, wake)
    }
    
    func stop() async {
        let activeWorker = worker
        activeWorker?.task.cancel()
        activeWorker?.wake.finish()
        await activeWorker?.task.value
        if worker?.task == activeWorker?.task {
            worker = nil
        }
    }
    
    func wake() {
        worker?.wake.yield(())
    }
    
    /// Failures from before the connection was restored must not delay the jobs any longer.
    func resumeAfterReconnection() {
        retries.removeAll()
        worker?.wake.yield(())
    }
    
    private enum DrainStep {
        case empty
        case processed
        case retryLater
        case waitReconnect
        case stopLoop
    }
    
    private func processNextJob(
        actions: [String],
        scheduler: JobScheduler,
    ) async -> DrainStep {
        let deferred = retries.filter { $0.value.after > .now }.keys
        let jobs: [Job]
        do {
            jobs = try await userStore.jobs.fetchNext(
                actions: actions,
                excludingConversationIDs: Array(deferred),
                limit: 1,
            )
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                return .stopLoop
            }
            return .retryLater
        }
        guard var job = jobs.first else {
            if deferred.isEmpty {
                retries.removeAll()
                return .empty
            }
            return .retryLater
        }
        let queuedConversationID = job.conversationID
        let result: DrainStep
        do {
            // Older control jobs kept the target device only inside the Blaze envelope.
            var outgoingParams: BlazeMessageParam?
            if let payload = job.blazeMessage {
                guard let envelope = try? JSONDecoder.default.decode(
                    BlazeMessage.self,
                    from: payload,
                ),
                      envelope.action == BlazeMessage.Action.createMessage.rawValue,
                      let params = envelope.params
                else {
                    return await discardRejectedJob(job)
                }
                outgoingParams = params
                job.sessionID = job.sessionID ?? params.sessionID
                job.conversationID = job.conversationID ?? params.conversationID
                job.userID = job.userID ?? params.recipientID
            }
            switch job.action {
            case Job.Action.resendKey.rawValue:
                try await handleResendKeyJob(job, scheduler: scheduler)
            case Job.Action.requestResendKey.rawValue:
                guard outgoingParams != nil else {
                    return await discardRejectedJob(job)
                }
                // Ensure the requesting ratchet marker is persisted before sending RESEND_KEY so a
                // crash between UserStore commit and SignalStore write still recovers cleanly.
                if let conversationID = job.conversationID, !conversationID.isEmpty,
                   let userID = job.userID, !userID.isEmpty
                {
                    let deviceID = SignalProtocolEngine.convertSessionIDToDeviceID(job.sessionID)
                    let senderAddress = SignalAddress(name: userID, deviceID: deviceID).storageIdentifier
                    try await signalStore.ratchetSenderKeys.save(
                        SignalRatchetSenderKey(
                            groupID: conversationID,
                            senderID: senderAddress,
                            status: RatchetStatus.requesting.rawValue,
                        ),
                    )
                }
                try await deliverControlBlazeJob(job, params: outgoingParams)
                try await userStore.jobs.delete(id: job.jobID)
            case Job.Action.requestResendMessages.rawValue:
                if job.blazeMessage == nil {
                    try await expandRequestResendMessagesTriggerJob(job, scheduler: scheduler)
                } else {
                    try await deliverControlBlazeJob(job, params: outgoingParams)
                    try await userStore.jobs.delete(id: job.jobID)
                }
            case Job.Action.sendNoKey.rawValue:
                try await deliverControlBlazeJob(job, params: outgoingParams)
                try await userStore.jobs.delete(id: job.jobID)
            case Job.Action.refreshSession.rawValue:
                guard let conversationID = job.conversationID, !conversationID.isEmpty,
                      let userID = job.userID, !userID.isEmpty
                else {
                    try await userStore.jobs.delete(id: job.jobID)
                    break
                }
                let fetchedSessions = try await conversationSynchronizer.fetchUserSessions(
                    userIDs: [userID],
                )
                let createdAt = Date().rfc3339String()
                let sessions = fetchedSessions.map { session in
                    ParticipantSession(
                        conversationID: conversationID,
                        userID: session.userID,
                        sessionID: session.sessionID,
                        sentToServer: nil,
                        createdAt: createdAt,
                        publicKey: session.publicKey,
                    )
                }
                let refreshed = try await userStore.completeParticipantSessionRefresh(
                    job: job,
                    conversationID: conversationID,
                    userID: userID,
                    sessions: sessions,
                )
                guard refreshed else {
                    break
                }
                await eventBus.emit(
                    .senderKeyChanged(
                        conversationID: conversationID,
                        userID: userID,
                        sessionID: "",
                    ),
                )
            default:
                try await userStore.jobs.delete(id: job.jobID)
            }
            if let id = job.conversationID {
                retries.removeValue(forKey: id)
            }
            return .processed
        } catch MessagingEngineError.invalidConversation {
            return await discardRejectedJob(job)
        } catch where MessagingEngineError.isPermanentHTTPRejection(error) {
            return await discardRejectedJob(job)
        } catch where MessagingEngineError.isPermanentSignalFailure(error) {
            logger.error(
                category: "SignalControlChannel",
                message: "Dropping control job with unusable Signal identity or key",
                metadata: [
                    "action": job.action,
                    "jobID": job.jobID,
                    "error": "\(error)",
                ],
            )
            return await discardRejectedJob(job)
        } catch let requestError as WebSocketClient.RequestError {
            result = await handleWebSocketFailure(requestError, for: job)
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                return .stopLoop
            }
            logger.warning(
                category: "SignalControlChannel",
                message: "Control job failed",
                metadata: [
                    "action": job.action,
                    "jobID": job.jobID,
                    "error": "\(error)",
                ],
            )
            result = .retryLater
        }
        if case .retryLater = result, let id = queuedConversationID, !id.isEmpty {
            let delay = min(retries[id].map { $0.delay * 2 } ?? Self.baseRetryDelay, Self.maxRetryDelay)
            retries[id] = (.now.advanced(by: delay), delay)
            return .processed
        }
        return result
    }
    
    private func expandRequestResendMessagesTriggerJob(_ job: Job, scheduler: JobScheduler) async throws {
        guard let conversationID = job.conversationID, !conversationID.isEmpty,
              let userID = job.userID, !userID.isEmpty
        else {
            try await userStore.jobs.delete(id: job.jobID)
            return
        }
        let sessionID: String? = job.sessionID.flatMap { $0.isEmpty ? nil : $0 }
        var pageJobs: [Job] = []
        var afterCreatedAt: String?
        var afterMessageID: String?
        while true {
            try Task.checkCancellation()
            let page = try await userStore.messages.fetchFailedMessagesPage(
                conversationID: conversationID,
                userID: userID,
                afterCreatedAt: afterCreatedAt,
                afterMessageID: afterMessageID,
                limit: Self.maxFailedMessagesPerResendRequest,
            )
            guard !page.isEmpty else {
                break
            }
            let messageIDs = page.map(\.messageID)
            let pageKey = "\(conversationID):\(userID):\(sessionID ?? ""):\(messageIDs.first ?? ""):\(messageIDs.last ?? "")"
            let pageJob = try Job.makePlainJSONControlJob(
                jobID: "request-resend-messages-page:\(pageKey)",
                action: .requestResendMessages,
                conversationID: conversationID,
                recipientID: userID,
                sessionID: sessionID,
                payload: PlainJSONMessagePayload(
                    action: PlainDataAction.resendMessages.rawValue,
                    messages: messageIDs,
                    messageID: nil,
                    ackMessages: nil,
                    content: nil,
                ),
            )
            pageJobs.append(pageJob)
            guard page.count == Self.maxFailedMessagesPerResendRequest, let last = page.last else {
                break
            }
            afterCreatedAt = last.createdAt
            afterMessageID = last.messageID
        }
        // Clear the requesting ratchet marker first while the trigger job is still durably persisted:
        // if clearing fails or the process exits, the trigger job retries cleanly on restart; once
        // cleared, atomically replace the trigger job with all paginated resend jobs.
        let deviceID = SignalProtocolEngine.convertSessionIDToDeviceID(sessionID)
        let senderAddress = SignalAddress(name: userID, deviceID: deviceID).storageIdentifier
        try await signalStore.ratchetSenderKeys.delete(
            groupID: conversationID,
            senderID: senderAddress,
        )
        try await scheduler.replace(job, with: pageJobs)
    }
    
    private func handleResendKeyJob(_ job: Job, scheduler: JobScheduler) async throws {
        guard let conversationID = job.conversationID, !conversationID.isEmpty,
              let userID = job.userID, !userID.isEmpty
        else {
            try await userStore.jobs.delete(id: job.jobID)
            return
        }
        let conversation = try await userStore.conversations.fetch(id: conversationID)
        if conversation?.status != ConversationStatus.success.rawValue {
            _ = try await conversationSynchronizer.syncConversation(conversationID: conversationID)
        }
        let sessionID = job.sessionID ?? ""
        let delivered = try await signalCoordinator.resendSenderKey(
            conversationID: conversationID,
            recipientID: userID,
            sessionID: sessionID,
        )
        if delivered {
            try await userStore.jobs.delete(id: job.jobID)
        } else {
            let noKey = try Job.makePlainJSONControlJob(
                jobID: UUID().uuidString.lowercased(),
                action: .sendNoKey,
                conversationID: conversationID,
                recipientID: userID,
                sessionID: sessionID.isEmpty ? nil : sessionID,
                payload: PlainJSONMessagePayload(
                    action: PlainDataAction.noKey.rawValue,
                    messages: nil,
                    messageID: nil,
                    ackMessages: nil,
                    content: nil,
                ),
            )
            try await scheduler.replace(job, with: [noKey])
        }
    }
    
    private func deliverControlBlazeJob(_ job: Job, params: BlazeMessageParam?) async throws {
        guard var params else {
            return
        }
        if let conversationID = job.conversationID, !conversationID.isEmpty {
            let sessionIDs = try await userStore.participantSessions.fetchSessionIDs(conversationID: conversationID)
            params.conversationChecksum = ConversationChecksumCalculator.checksum(sessionIDs: sessionIDs)
        }
        let message = BlazeMessage(
            id: UUID().uuidString.lowercased(),
            action: .createMessage,
            params: params,
        )
        _ = try await webSocketClient.request(message, timeout: Self.rpcTimeout)
    }
    
    private func handleWebSocketFailure(
        _ error: WebSocketClient.RequestError,
        for job: Job,
    ) async -> DrainStep {
        switch error {
        case .cancelled:
            return .stopLoop
        case .notConnected, .disconnected:
            return .waitReconnect
        case .timedOut, .sendFailed:
            return .retryLater
        case .framing:
            return await discardRejectedJob(job)
        case let .response(apiError):
            if apiError == .invalidConversationChecksum,
               let conversationID = job.conversationID, !conversationID.isEmpty
            {
                _ = try? await conversationSynchronizer.syncConversation(conversationID: conversationID)
                return .retryLater
            }
            if apiError == .forbidden
                || apiError == .invalidRequestBody
                || apiError == .invalidRequestData
                || apiError == .notFound
            {
                logger.warning(
                    category: "SignalControlChannel",
                    message: "Dropping rejected control job",
                    metadata: [
                        "action": job.action,
                        "code": "\(apiError.code)",
                    ],
                )
                return await discardRejectedJob(job)
            }
            return .retryLater
        }
    }
    
    private func discardRejectedJob(_ job: Job) async -> DrainStep {
        do {
            if job.action == Job.Action.requestResendKey.rawValue,
               let conversationID = job.conversationID, let userID = job.userID
            {
                let deviceID = SignalProtocolEngine.convertSessionIDToDeviceID(job.sessionID)
                let address = SignalAddress(name: userID, deviceID: deviceID)
                try await signalStore.ratchetSenderKeys.delete(
                    groupID: conversationID,
                    senderID: address.storageIdentifier,
                )
            }
            try await userStore.jobs.delete(job)
            return .processed
        } catch {
            return MessagingEngineError.isLifecycleInterruption(error) ? .stopLoop : .retryLater
        }
    }
    
}
