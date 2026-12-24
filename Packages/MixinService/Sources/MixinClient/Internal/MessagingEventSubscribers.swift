import Foundation
import MessagingEngine
import os

/// Lock-protected, so that a subscription can be made synchronously before reading the storage.
final class MessagingEventSubscribers: Sendable {
    
    private struct State {
        var continuations: [UUID: AsyncStream<MessagingEvent>.Continuation] = [:]
        var isFinished = false
    }
    
    private let state = OSAllocatedUnfairLock(initialState: State())
    
    func subscribe() -> AsyncStream<MessagingEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: MessagingEvent.self)
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { state in
                _ = state.continuations.removeValue(forKey: id)
            }
        }
        let isFinished = state.withLock { state in
            if !state.isFinished {
                state.continuations[id] = continuation
            }
            return state.isFinished
        }
        if isFinished {
            continuation.finish()
        }
        return stream
    }
    
    func yield(_ event: MessagingEvent) {
        state.withLock { state in
            for continuation in state.continuations.values {
                continuation.yield(event)
            }
        }
    }
    
    func finish() {
        let continuations = state.withLock { state in
            state.isFinished = true
            let continuations = Array(state.continuations.values)
            state.continuations.removeAll()
            return continuations
        }
        // Finishing calls `onTermination` synchronously, which acquires the lock
        for continuation in continuations {
            continuation.finish()
        }
    }
    
}
