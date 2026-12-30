import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

actor CallSignalingChannel {
    
    static let defaultRPCTimeout: Duration = .seconds(10)
    
    private static let baseRetryDelay: Duration = .milliseconds(500)
    private static let maxRetryDelay: Duration = .seconds(15)
    private static let maxChecksumRetryCount = 3
    
    private enum DrainStep {
        case empty
        case processed
        case retryLater
        case waitReconnect
        case stopLoop
    }
    
    private let account: MessagingAccountContext
    private let process: ProcessProfile
    private let lease: ExclusiveLease
    private let userStore: UserStore
    private let httpClient: HTTPClient
    private let webSocketClient: WebSocketClient
    private let conversationSynchronizer: ConversationSynchronizer
    private let signalCoordinator: SignalSessionCoordinator
    private let logger: MixinLogger
    
    private var worker: (task: Task<Void, Never>, wake: AsyncStream<Void>.Continuation)?
    private var queuedSignalPolicy: (@Sendable (MessageCategory) async -> Bool)?
    private var inFlightQueuedCallJob = false
    private var retries: [String: (after: ContinuousClock.Instant, delay: Duration)] = [:]
    
    init(
        account: MessagingAccountContext,
        process: ProcessProfile,
        lease: ExclusiveLease,
        userStore: UserStore,
        httpClient: HTTPClient,
        webSocketClient: WebSocketClient,
        conversationSynchronizer: ConversationSynchronizer,
        signalCoordinator: SignalSessionCoordinator,
        logger: MixinLogger,
    ) {
        self.account = account
        self.process = process
        self.lease = lease
        self.userStore = userStore
        self.httpClient = httpClient
        self.webSocketClient = webSocketClient
        self.conversationSynchronizer = conversationSynchronizer
        self.signalCoordinator = signalCoordinator
        self.logger = logger
    }
    
    deinit {
        worker?.task.cancel()
    }
    
    func start() {
        guard process == .mainApp, worker == nil else {
            return
        }
        retries.removeAll()
        let (wakes, wake) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task { [weak self] in
            var iterator = wakes.makeAsyncIterator()
            var retryDelay = Self.baseRetryDelay
            while !Task.isCancelled, let step = await self?.processNextQueuedCallJob() {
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
    
    func setQueuedSignalPolicy(
        _ policy: (@Sendable (MessageCategory) async -> Bool)?,
    ) {
        queuedSignalPolicy = policy
    }
    
    func hasPendingCallJobs() async -> Bool {
        guard lease.isActive else {
            return false
        }
        if inFlightQueuedCallJob {
            return true
        }
        do {
            // The query also returns ordinary messages, which belong to SendPipeline.
            var previous: Job?
            repeat {
                let jobs = try await userStore.jobs.fetchQueuedCallMessageJobs(after: previous, limit: 64)
                let hasCallJob = jobs.contains { job in
                    let envelope = job.blazeMessage.flatMap {
                        try? JSONDecoder.default.decode(BlazeMessage.self, from: $0)
                    }
                    return envelope?.action == BlazeMessage.Action.createCall.rawValue
                }
                if hasCallJob {
                    return true
                }
                previous = jobs.last
            } while previous != nil
            return false
        } catch {
            return false
        }
    }
    
    func sendWebRTCSignal(
        _ request: WebRTCSignalRequest,
        timeout: Duration,
    ) async throws(MessagingEngineError) {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard request.category.isWebRTC else {
            throw .invalidMessage("Unsupported WebRTC call category: \(request.category.rawValue)")
        }
        guard !request.conversationID.isEmpty else {
            throw .invalidConversation(request.conversationID)
        }
        guard !request.recipientID.isEmpty else {
            throw .invalidMessage("WebRTC recipient ID must not be empty")
        }
        guard !request.messageID.isEmpty else {
            throw .invalidMessage("WebRTC message ID must not be empty")
        }
        do {
            let param = request.makeBlazeMessageParam(conversationChecksum: nil)
            try await deliverCreateCall(
                param: param,
                conversationID: request.conversationID,
                recipientID: request.recipientID,
                timeout: timeout,
            )
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func enqueueWebRTCSignal(
        _ request: WebRTCSignalRequest,
    ) async throws(MessagingEngineError) {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard request.category.isWebRTC else {
            throw .invalidMessage("Unsupported WebRTC call category: \(request.category.rawValue)")
        }
        guard !request.conversationID.isEmpty else {
            throw .invalidConversation(request.conversationID)
        }
        guard !request.recipientID.isEmpty else {
            throw .invalidMessage("WebRTC recipient ID must not be empty")
        }
        guard !request.messageID.isEmpty else {
            throw .invalidMessage("WebRTC message ID must not be empty")
        }
        do {
            let job = try Job.makeWebRTCCallJob(request: request)
            try await userStore.jobs.insertIfAbsent(job)
            await webSocketClient.wakeForOutgoingMessage()
            wake()
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func sendKrakenRequest(
        _ request: KrakenRequest,
        timeout: Duration,
    ) async throws(MessagingEngineError) -> BlazeMessageData {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard !request.conversationID.isEmpty else {
            throw .invalidConversation(request.conversationID)
        }
        switch request.action {
        case let .invite(recipientIDs):
            guard !recipientIDs.isEmpty else {
                throw .invalidMessage("Kraken invite requires at least one recipient ID")
            }
        case let .publish(sdp), let .answer(sdp):
            guard !sdp.isEmpty else {
                throw .invalidMessage("Kraken SDP must not be empty")
            }
        case let .trickle(candidate):
            guard !candidate.isEmpty else {
                throw .invalidMessage("Kraken ICE candidate must not be empty")
            }
        case let .decline(recipientID):
            guard !recipientID.isEmpty else {
                throw .invalidMessage("Kraken decline requires a non-empty recipient ID")
            }
        case let .restart(sdp):
            guard let trackID = request.trackID, !trackID.isEmpty else {
                throw .invalidMessage("Kraken restart requires a non-empty track ID")
            }
            guard !sdp.isEmpty else {
                throw .invalidMessage("Kraken restart SDP must not be empty")
            }
        case .subscribe, .end, .cancel:
            break
        }
        do {
            for attempt in 0..<Self.maxChecksumRetryCount {
                try Task.checkCancellation()
                guard lease.isActive else {
                    throw MessagingEngineError.lifecycleInterrupted
                }
                let checksum = try await ConversationChecksumCalculator.checksum(
                    conversationID: request.conversationID,
                    in: userStore,
                )
                let param = request.makeBlazeMessageParam(
                    messageID: UUID().uuidString.lowercased(),
                    conversationChecksum: checksum,
                )
                let blazeMessage = BlazeMessage(
                    id: UUID().uuidString.lowercased(),
                    action: .createKraken,
                    params: param,
                )
                do {
                    let response = try await webSocketClient.request(blazeMessage, timeout: timeout)
                    guard case let .message(data) = response.data else {
                        throw BlazeFramingError.decodingFailed
                    }
                    return data
                } catch WebSocketClient.RequestError.response(let apiError)
                    where apiError == .invalidConversationChecksum && attempt + 1 < Self.maxChecksumRetryCount
                {
                    _ = try await conversationSynchronizer.syncConversation(
                        conversationID: request.conversationID,
                    )
                    do {
                        _ = try await signalCoordinator.ensureSenderKeysDistributed(
                            conversationID: request.conversationID,
                            deadline: nil,
                        )
                    } catch {
                        if MessagingEngineError.isLifecycleInterruption(error) {
                            throw error
                        }
                    }
                    continue
                }
            }
            throw MessagingEngineError.transportUnavailable
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func listKrakenPeers(
        conversationID: String,
        timeout: Duration,
    ) async throws(MessagingEngineError) -> [KrakenPeer] {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard !conversationID.isEmpty else {
            throw .invalidConversation(conversationID)
        }
        do {
            for attempt in 0..<Self.maxChecksumRetryCount {
                try Task.checkCancellation()
                guard lease.isActive else {
                    throw MessagingEngineError.lifecycleInterrupted
                }
                let checksum = try await ConversationChecksumCalculator.checksum(
                    conversationID: conversationID,
                    in: userStore,
                )
                let param = BlazeMessageParam(
                    conversationID: conversationID,
                    category: "KRAKEN_LIST",
                    messageID: UUID().uuidString.lowercased(),
                    conversationChecksum: checksum,
                )
                let blazeMessage = BlazeMessage(
                    id: UUID().uuidString.lowercased(),
                    action: .listKrakenPeers,
                    params: param,
                )
                do {
                    let response = try await webSocketClient.request(blazeMessage, timeout: timeout)
                    guard let payload = response.data else {
                        return []
                    }
                    guard case let .krakenPeers(peers) = payload else {
                        throw BlazeFramingError.decodingFailed
                    }
                    return peers.filter { $0.userID != account.userID }
                } catch WebSocketClient.RequestError.response(let apiError)
                    where apiError == .invalidConversationChecksum && attempt + 1 < Self.maxChecksumRetryCount
                {
                    _ = try await conversationSynchronizer.syncConversation(
                        conversationID: conversationID,
                    )
                    do {
                        _ = try await signalCoordinator.ensureSenderKeysDistributed(
                            conversationID: conversationID,
                            deadline: nil,
                        )
                    } catch {
                        if MessagingEngineError.isLifecycleInterruption(error) {
                            throw error
                        }
                    }
                    continue
                }
            }
            throw MessagingEngineError.transportUnavailable
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func turnServers() async throws(MessagingEngineError) -> [TURNServerResponse] {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        do {
            return try await httpClient.turnServers()
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    private func deliverCreateCall(
        param initialParam: BlazeMessageParam,
        conversationID: String,
        recipientID: String,
        timeout: Duration,
    ) async throws {
        var param = initialParam
        for attempt in 0..<Self.maxChecksumRetryCount {
            try Task.checkCancellation()
            guard lease.isActive else {
                throw MessagingEngineError.lifecycleInterrupted
            }
            let conversation = try await conversationSynchronizer.ensureConversationReadyForSending(
                conversationID: conversationID,
                fallbackRecipientID: recipientID,
            )
            guard conversation.status == ConversationStatus.success.rawValue else {
                throw MessagingEngineError.invalidConversation(conversationID)
            }
            param.conversationChecksum = try await ConversationChecksumCalculator.checksum(
                conversationID: conversationID,
                in: userStore,
            )
            let blazeMessage = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .createCall,
                params: param,
            )
            do {
                _ = try await webSocketClient.request(blazeMessage, timeout: timeout)
                return
            } catch WebSocketClient.RequestError.response(let apiError)
                where apiError == .invalidConversationChecksum && attempt + 1 < Self.maxChecksumRetryCount
            {
                _ = try await conversationSynchronizer.syncConversation(
                    conversationID: conversationID,
                )
                continue
            }
        }
        throw MessagingEngineError.transportUnavailable
    }
    
    private func processNextQueuedCallJob() async -> DrainStep {
        guard !Task.isCancelled, lease.isActive else {
            return .stopLoop
        }
        let now = ContinuousClock.now
        let deferred = Set(retries.filter { $0.value.after > now }.keys)
        var selected: (job: Job, param: BlazeMessageParam, conversationID: String)?
        do {
            var previous: Job?
            scanLoop: repeat {
                try Task.checkCancellation()
                let jobs = try await userStore.jobs.fetchQueuedCallMessageJobs(after: previous, limit: 64)
                for job in jobs {
                    guard let payload = job.blazeMessage,
                          let envelope = try? JSONDecoder.default.decode(
                              BlazeMessage.self,
                              from: payload,
                          ),
                          envelope.action == BlazeMessage.Action.createCall.rawValue
                    else {
                        continue
                    }
                    guard let param = envelope.params,
                          let conversationID = param.conversationID ?? job.conversationID,
                          !conversationID.isEmpty
                    else {
                        try await userStore.jobs.delete(id: job.jobID)
                        return .processed
                    }
                    if deferred.contains(conversationID) {
                        continue
                    }
                    selected = (job: job, param: param, conversationID: conversationID)
                    break scanLoop
                }
                previous = jobs.last
            } while previous != nil
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                return .stopLoop
            }
            return .retryLater
        }
        
        guard let (job, param, conversationID) = selected else {
            if deferred.isEmpty {
                retries.removeAll()
                return .empty
            }
            return .retryLater
        }
        
        guard let rawCategory = param.category,
              let category = MessageCategory(rawValue: rawCategory),
              category.isWebRTC,
              let recipientID = param.recipientID ?? job.userID,
              !recipientID.isEmpty
        else {
            try? await userStore.jobs.delete(id: job.jobID)
            return .processed
        }
        
        let isEphemeralActiveCallSignal = category == .webRTCAudioOffer
            || category == .webRTCAudioAnswer
            || category == .webRTCICECandidate
        if isEphemeralActiveCallSignal {
            let shouldSend: Bool
            if let queuedSignalPolicy {
                shouldSend = await queuedSignalPolicy(category)
            } else {
                shouldSend = false
            }
            if !shouldSend {
                try? await userStore.jobs.delete(id: job.jobID)
                retries.removeValue(forKey: conversationID)
                return .processed
            }
        }
        
        inFlightQueuedCallJob = true
        defer {
            inFlightQueuedCallJob = false
        }
        do {
            try await deliverCreateCall(
                param: param,
                conversationID: conversationID,
                recipientID: recipientID,
                timeout: Self.defaultRPCTimeout,
            )
            try await userStore.jobs.delete(id: job.jobID)
            retries.removeValue(forKey: conversationID)
            return .processed
        } catch let requestError as WebSocketClient.RequestError {
            switch requestError {
            case .cancelled:
                return .stopLoop
            case .notConnected, .disconnected:
                return .waitReconnect
            case .timedOut, .sendFailed:
                let delay = min(retries[conversationID].map { $0.delay * 2 } ?? Self.baseRetryDelay, Self.maxRetryDelay)
                retries[conversationID] = (.now.advanced(by: delay), delay)
                return .processed
            case .framing:
                try? await userStore.jobs.delete(id: job.jobID)
                retries.removeValue(forKey: conversationID)
                return .processed
            case let .response(apiError):
                if apiError == .invalidConversationChecksum {
                    _ = try? await conversationSynchronizer.syncConversation(conversationID: conversationID)
                    let delay = min(retries[conversationID].map { $0.delay * 2 } ?? Self.baseRetryDelay, Self.maxRetryDelay)
                    retries[conversationID] = (.now.advanced(by: delay), delay)
                    return .processed
                }
                if apiError == .forbidden
                    || apiError == .invalidRequestBody
                    || apiError == .invalidRequestData
                    || apiError == .notFound
                {
                    logger.warning(
                        category: "CallSignalingChannel",
                        message: "Dropping rejected queued CREATE_CALL job",
                        metadata: [
                            "jobID": job.jobID,
                            "category": category.rawValue,
                            "code": "\(apiError.code)",
                        ],
                    )
                    try? await userStore.jobs.delete(id: job.jobID)
                    retries.removeValue(forKey: conversationID)
                    return .processed
                }
                let delay = min(retries[conversationID].map { $0.delay * 2 } ?? Self.baseRetryDelay, Self.maxRetryDelay)
                retries[conversationID] = (.now.advanced(by: delay), delay)
                return .processed
            }
        } catch MessagingEngineError.invalidConversation {
            try? await userStore.jobs.delete(id: job.jobID)
            retries.removeValue(forKey: conversationID)
            return .processed
        } catch where MessagingEngineError.isPermanentHTTPRejection(error) {
            try? await userStore.jobs.delete(id: job.jobID)
            retries.removeValue(forKey: conversationID)
            return .processed
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                return .stopLoop
            }
            logger.warning(
                category: "CallSignalingChannel",
                message: "Queued CREATE_CALL job failed; will retry",
                metadata: [
                    "jobID": job.jobID,
                    "category": category.rawValue,
                    "error": "\(error)",
                ],
            )
            let delay = min(retries[conversationID].map { $0.delay * 2 } ?? Self.baseRetryDelay, Self.maxRetryDelay)
            retries[conversationID] = (.now.advanced(by: delay), delay)
            return .processed
        }
    }
    
}
