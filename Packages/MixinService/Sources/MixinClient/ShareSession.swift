import Foundation
import os

public enum ShareOpenOutcome: Sendable {
    case active(ShareSession)
    /// Another process owns the runtime. Shares can be staged for the main app to send.
    case lockBusy(PendingShareSession)
    case degraded(ExtensionDegradedReason)
}

public final class ShareSession: Sendable {
    
    private struct PreemptionState {
        var reason: ExtensionDegradedReason?
        var finished = false
        var subscribers: [UUID: AsyncStream<ExtensionDegradedReason>.Continuation] = [:]
    }
    
    public let account: Account
    public let container: AppGroupContainer
    public let userStore: UserStore
    public let attachments: AttachmentStorageLocation
    public let logs: MixinLoggers
    
    private let messaging: MessagingEngine
    private let lease: ExclusiveLease
    private let preemptionState = OSAllocatedUnfairLock(initialState: PreemptionState())
    
    public var isActive: Bool {
        lease.isActive
    }
    
    init(runtime: SignedInRuntime, container: AppGroupContainer) {
        self.account = runtime.account
        self.container = container
        self.lease = runtime.lease
        self.userStore = runtime.storage.userStore
        self.messaging = runtime.messaging
        self.attachments = runtime.attachments
        self.logs = MixinLoggers(fileLogSink: runtime.fileLogSink)
    }
    
    deinit {
        finishPreemptionStreams()
    }
    
    /// Emits when the main app requests the lock or the current version must stop.
    public func preemptionEvents() -> AsyncStream<ExtensionDegradedReason> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: ExtensionDegradedReason.self)
        let snapshot: (reason: ExtensionDegradedReason?, finished: Bool) = preemptionState.withLock { state in
            if state.finished {
                return (state.reason, true)
            }
            state.subscribers[id] = continuation
            return (state.reason, false)
        }
        if let reason = snapshot.reason {
            continuation.yield(reason)
        }
        if snapshot.finished {
            continuation.finish()
        } else {
            continuation.onTermination = { [weak self] _ in
                self?.preemptionState.withLock { state in
                    _ = state.subscribers.removeValue(forKey: id)
                }
            }
        }
        return stream
    }
    
    public func enqueueSharedItems(
        _ items: [SharedMediaInput],
        conversationID: String,
        recipientID: String?,
    ) async throws(MessagingEngineError) -> [Message] {
        try await messaging.enqueueSharedItems(
            items,
            conversationID: conversationID,
            recipientID: recipientID,
        )
    }
    
    /// Enqueues what `PendingShareSession` has staged, if the lock has been released since then.
    public func enqueuePendingShares() async throws(MessagingEngineError) {
        try await messaging.enqueuePendingShares()
    }
    
    public func drainOutgoingMessages(
        until deadline: ContinuousClock.Instant,
    ) async throws(MessagingEngineError) -> MessagingEngine.DrainOutcome {
        try await messaging.drainOutgoingMessages(until: deadline)
    }
    
    func notifyPreemption(reason: ExtensionDegradedReason) {
        let continuations: [AsyncStream<ExtensionDegradedReason>.Continuation] = preemptionState.withLock { state in
            state.reason = reason
            return Array(state.subscribers.values)
        }
        for continuation in continuations {
            continuation.yield(reason)
        }
    }
    
    func finishPreemptionStreams() {
        let continuations: [AsyncStream<ExtensionDegradedReason>.Continuation] = preemptionState.withLock { state in
            state.finished = true
            let current = Array(state.subscribers.values)
            state.subscribers.removeAll()
            return current
        }
        for continuation in continuations {
            continuation.finish()
        }
    }
    
}
