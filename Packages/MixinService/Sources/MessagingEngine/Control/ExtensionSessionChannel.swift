import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

actor ExtensionSessionChannel {
    
    private static let rpcTimeout: Duration = .seconds(10)
    private static let baseRetryDelay: Duration = .milliseconds(500)
    private static let maxRetryDelay: Duration = .seconds(15)
    
    private enum DrainStep {
        case empty
        case processed
        case retryLater
        case waitReconnect
        case stopLoop
    }
    
    private let account: MessagingAccountContext
    private let process: ProcessProfile
    private let userStore: UserStore
    private let userDefaults: AccountUserDefaults
    private let webSocketClient: WebSocketClient
    private let logger: MixinLogger
    
    private var worker: (task: Task<Void, Never>, wake: AsyncStream<Void>.Continuation)?
    
    init(
        account: MessagingAccountContext,
        process: ProcessProfile,
        userStore: UserStore,
        userDefaults: AccountUserDefaults,
        webSocketClient: WebSocketClient,
        logger: MixinLogger,
    ) {
        self.account = account
        self.process = process
        self.userStore = userStore
        self.userDefaults = userDefaults
        self.webSocketClient = webSocketClient
        self.logger = logger
    }
    
    deinit {
        worker?.task.cancel()
    }
    
    func start() {
        guard process == .mainApp, worker == nil else {
            return
        }
        let (wakes, wake) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task { [weak self] in
            var iterator = wakes.makeAsyncIterator()
            var retryDelay = Self.baseRetryDelay
            while !Task.isCancelled, let step = await self?.processNextBatch() {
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
    
    func sendDeviceTransferCommand(
        _ content: String,
        conversationID: String,
        sessionID: String,
    ) async throws(MessagingEngineError) {
        guard !conversationID.isEmpty else {
            throw .invalidConversation(conversationID)
        }
        guard !sessionID.isEmpty else {
            throw .invalidMessage("Device transfer session ID must not be empty")
        }
        guard !content.isEmpty else {
            throw .invalidMessage("Device transfer command content must not be empty")
        }
        do {
            let payload = PlainJSONMessagePayload(
                action: PlainDataAction.deviceTransfer.rawValue,
                messages: nil,
                messageID: nil,
                ackMessages: nil,
                content: content,
            )
            let encodedPayload = try JSONEncoder.default.encode(payload)
            let param = BlazeMessageParam(
                conversationID: conversationID,
                recipientID: account.userID,
                category: MessageCategory.plainJSON.rawValue,
                dataBase64: encodedPayload.base64RawURLEncodedString(),
                status: MessageStatus.sending.rawValue,
                messageID: UUID().uuidString.lowercased(),
                sessionID: sessionID,
            )
            let request = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .createMessage,
                params: param,
            )
            _ = try await webSocketClient.request(request, timeout: Self.rpcTimeout)
            logger.info(
                category: "ExtensionSessionChannel",
                message: "Sent device transfer command",
                metadata: [
                    "conversationID": conversationID,
                    "sessionID": sessionID,
                ],
            )
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    private func processNextBatch() async -> DrainStep {
        guard !Task.isCancelled else {
            return .stopLoop
        }
        do {
            let jobs = try await userStore.jobs.fetchNext(
                actions: [
                    Job.Action.sendSessionMessage.rawValue,
                    Job.Action.sendSessionMessages.rawValue,
                ],
                limit: Job.maxSessionSyncBatchSize,
            )
            guard let first = jobs.first else {
                return .empty
            }
            guard let sessionID = userDefaults.account[.extensionSession], !sessionID.isEmpty else {
                try await userStore.jobs.delete(ids: jobs.map(\.jobID))
                return .processed
            }
            
            if first.action == Job.Action.sendSessionMessages.rawValue {
                guard let payload = first.blazeMessage,
                      let request = try? JSONDecoder.default.decode(
                          BlazeMessage.self,
                          from: payload,
                      )
                else {
                    try await userStore.jobs.delete(id: first.jobID)
                    return .processed
                }
                return try await deliver(
                    request: request,
                    jobIDs: [first.jobID],
                )
            }
            
            let singleJobs = jobs.filter { $0.action == Job.Action.sendSessionMessage.rawValue }
            var validJobs: [Job] = []
            var malformedJobIDs: [String] = []
            for job in singleJobs {
                if let messageID = job.messageID, !messageID.isEmpty,
                   let status = job.status, !status.isEmpty
                {
                    validJobs.append(job)
                } else {
                    malformedJobIDs.append(job.jobID)
                }
            }
            if !malformedJobIDs.isEmpty {
                try await userStore.jobs.delete(ids: malformedJobIDs)
            }
            guard !validJobs.isEmpty,
                  let conversationID = validJobs.compactMap(\.conversationID).first(where: { !$0.isEmpty })
            else {
                try await userStore.jobs.delete(ids: validJobs.map(\.jobID))
                return .processed
            }
            
            let readMessageIDs = validJobs.compactMap { job -> String? in
                guard job.status == MessageStatus.read.rawValue else {
                    return nil
                }
                return job.messageID
            }
            let expireAtByMessageID = try await userStore.messages.fetchExpireAt(
                messageIDs: readMessageIDs,
            )
            let ackMessages: [TransferMessage] = validJobs.compactMap { job in
                guard let messageID = job.messageID, let status = job.status else {
                    return nil
                }
                let expireAt = status == MessageStatus.read.rawValue
                    ? expireAtByMessageID[messageID]
                    : nil
                return TransferMessage(
                    messageID: messageID,
                    recipientID: nil,
                    dataBase64: nil,
                    status: status,
                    sessionID: nil,
                    expireAt: expireAt,
                )
            }
            let payload = PlainJSONMessagePayload(
                action: PlainDataAction.acknowledgeMessageReceipts.rawValue,
                messages: nil,
                messageID: nil,
                ackMessages: ackMessages,
                content: nil,
            )
            let encodedPayload = try JSONEncoder.default.encode(payload)
            let param = BlazeMessageParam(
                conversationID: conversationID,
                recipientID: account.userID,
                category: MessageCategory.plainJSON.rawValue,
                dataBase64: encodedPayload.base64RawURLEncodedString(),
                status: MessageStatus.sending.rawValue,
                messageID: UUID().uuidString.lowercased(),
                sessionID: sessionID,
            )
            let request = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .createMessage,
                params: param,
            )
            return try await deliver(
                request: request,
                jobIDs: validJobs.map(\.jobID),
            )
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                return .stopLoop
            }
            logger.warning(
                category: "ExtensionSessionChannel",
                message: "Session sync batch failed",
                metadata: ["error": "\(error)"],
            )
            return .retryLater
        }
    }
    
    private func deliver(
        request: BlazeMessage,
        jobIDs: [String],
    ) async throws -> DrainStep {
        do {
            _ = try await webSocketClient.request(request, timeout: Self.rpcTimeout)
            try await userStore.jobs.delete(ids: jobIDs)
            return .processed
        } catch let requestError as WebSocketClient.RequestError {
            switch requestError {
            case .cancelled:
                return .stopLoop
            case .notConnected, .disconnected:
                return .waitReconnect
            case .timedOut, .sendFailed:
                return .retryLater
            case .framing:
                try await userStore.jobs.delete(ids: jobIDs)
                return .processed
            case let .response(apiError):
                if apiError == .forbidden
                    || apiError == .invalidRequestBody
                    || apiError == .invalidRequestData
                    || apiError == .notFound
                {
                    logger.warning(
                        category: "ExtensionSessionChannel",
                        message: "Dropping rejected session sync batch",
                        metadata: [
                            "count": "\(jobIDs.count)",
                            "code": "\(apiError.code)",
                        ],
                    )
                    try await userStore.jobs.delete(ids: jobIDs)
                    return .processed
                }
                return .retryLater
            }
        }
    }
    
}
