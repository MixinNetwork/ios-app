import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

actor AckDispatcher {
    
    private static let baseRetryDelay: Duration = .milliseconds(500)
    private static let maxRetryDelay: Duration = .seconds(30)
    
    private let userStore: UserStore
    private let httpClient: HTTPClient
    private let logger: MixinLogger
    
    private var worker: (task: Task<Void, Never>, wake: AsyncStream<Void>.Continuation)?
    private var isStopped = false
    private var isAuthPaused = false
    private var pendingFlushes: [UUID: AsyncStream<Void>.Continuation] = [:]
    
    init(
        userStore: UserStore,
        httpClient: HTTPClient,
        logger: MixinLogger,
    ) {
        self.userStore = userStore
        self.httpClient = httpClient
        self.logger = logger
    }
    
    deinit {
        worker?.task.cancel()
    }
    
    func start() {
        isStopped = false
        startWorkerIfNeeded()
    }
    
    func stop() async {
        isStopped = true
        guard let worker else {
            return
        }
        worker.task.cancel()
        worker.wake.finish()
        await worker.task.value
        if self.worker?.task == worker.task {
            finishWorker()
        }
    }
    
    func wake(resumeAfterAuthenticationFailure: Bool) {
        if resumeAfterAuthenticationFailure {
            isAuthPaused = false
        }
        worker?.wake.yield(())
    }
    
    /// Best-effort bounded flush used by Notification Service Extension before teardown.
    func flush(deadline: ContinuousClock.Instant) async {
        guard !Task.isCancelled, !isStopped, ContinuousClock.now < deadline else {
            return
        }
        // A notification already in local storage can reach flush before the engine starts.
        startWorkerIfNeeded()
        guard let worker, !worker.task.isCancelled else {
            return
        }
        let id = UUID()
        let (completion, reply) = AsyncStream<Void>.makeStream()
        pendingFlushes[id] = reply
        defer { pendingFlushes.removeValue(forKey: id) }
        worker.wake.yield(())
        try? await MessagingDeadline.run(until: deadline) {
            for await _ in completion {}
        }
    }
    
    private enum BatchOutcome: Sendable {
        case waitForWake
        case drainedMore
        case transientFailure
        case stopLoop
    }
    
    private func startWorkerIfNeeded() {
        guard worker == nil else {
            return
        }
        isAuthPaused = false
        let (wakes, wake) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task { [weak self] in
            var iterator = wakes.makeAsyncIterator()
            var retryDelay = Self.baseRetryDelay
            while !Task.isCancelled, let outcome = await self?.drainOneBatch() {
                switch outcome {
                case .drainedMore:
                    retryDelay = Self.baseRetryDelay
                case .waitForWake:
                    retryDelay = Self.baseRetryDelay
                    _ = await iterator.next()
                case .transientFailure:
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
    
    private func finishWorker() {
        worker = nil
        pendingFlushes.values.forEach { $0.finish() }
        pendingFlushes.removeAll()
    }
    
    private func drainOneBatch() async -> BatchOutcome {
        guard !Task.isCancelled else {
            return .stopLoop
        }
        guard !isAuthPaused else {
            // Nothing can be sent until the session is valid again, so don't hold flushes until their deadline.
            pendingFlushes.values.forEach { $0.finish() }
            return .waitForWake
        }
        // A flush arriving during this read needs its own, later observation of an empty queue.
        let flushesBeforeRead = pendingFlushes.values
        do {
            let jobs = try await userStore.jobs.fetchNext(
                actions: [
                    Job.Action.sendAckMessage.rawValue,
                    Job.Action.sendAckMessages.rawValue,
                    Job.Action.sendDeliveredAckMessage.rawValue,
                ],
                limit: Job.maxAckBatchSize,
            )
            guard !jobs.isEmpty else {
                flushesBeforeRead.forEach { $0.finish() }
                return .waitForWake
            }
            
            var messages: [TransferMessage] = []
            var includedJobIDs: [String] = []
            var malformedJobIDs: [String] = []
            var splitJob: (jobID: String, remaining: [TransferMessage])?
            
            for job in jobs {
                let extracted = job.acknowledgements()
                guard !extracted.isEmpty else {
                    malformedJobIDs.append(job.jobID)
                    continue
                }
                if messages.isEmpty && extracted.count > Job.maxAckBatchSize {
                    messages = Array(extracted.prefix(Job.maxAckBatchSize))
                    splitJob = (
                        jobID: job.jobID,
                        remaining: Array(extracted.dropFirst(Job.maxAckBatchSize)),
                    )
                    break
                }
                if messages.count + extracted.count > Job.maxAckBatchSize {
                    break
                }
                messages.append(contentsOf: extracted)
                includedJobIDs.append(job.jobID)
                if messages.count >= Job.maxAckBatchSize {
                    break
                }
            }
            
            try Task.checkCancellation()
            try await userStore.jobs.delete(ids: malformedJobIDs)
            guard !messages.isEmpty else {
                return .drainedMore
            }
            try Task.checkCancellation()
            do {
                let requests = messages.compactMap { message in
                    message.status.map { AckMessageRequest(messageID: message.messageID, status: $0) }
                }
                try await httpClient.acknowledgements(requests)
            } catch where MessagingEngineError.isPermanentHTTPRejection(error) {
                logger.warning(
                    category: "AckDispatcher",
                    message: "Discarding rejected ACK batch",
                    metadata: ["count": "\(messages.count)", "error": "\(error)"],
                )
            }
            try Task.checkCancellation()
            if let splitJob {
                let encoded = try Job.encodeBatchAckBlazeMessage(messages: splitJob.remaining)
                try await userStore.jobs.updateBlazeMessage(jobID: splitJob.jobID, blazeMessage: encoded)
            } else {
                try await userStore.jobs.delete(ids: includedJobIDs)
            }
            return .drainedMore
        } catch HTTPClient.HTTPClientError.unauthorized {
            isAuthPaused = true
            pendingFlushes.values.forEach { $0.finish() }
            return .waitForWake
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                finishWorker()
                return .stopLoop
            }
            logger.warning(
                category: "AckDispatcher",
                message: "Failed to drain HTTP ACK batch",
                metadata: ["error": "\(error)"],
            )
            return .transientFailure
        }
    }
    
}
