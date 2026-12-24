import Foundation
import os

/// Runtime-local progress. The database remains the source of truth for completed files.
final class AttachmentTransferMonitor: Sendable {
    
    private typealias Continuation = AsyncStream<AttachmentTransferState>.Continuation
    
    private struct Storage {
        var active: [AttachmentID: AttachmentTransferState] = [:]
        var subscribers: [AttachmentID: [UUID: Continuation]] = [:]
    }
    
    private let storage = OSAllocatedUnfairLock(initialState: Storage())
    
    func state(for key: AttachmentID) -> AttachmentTransferState? {
        storage.withLock { $0.active[key] }
    }
    
    func states(for key: AttachmentID, initial: AttachmentTransferState) -> AsyncStream<AttachmentTransferState> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(
            of: AttachmentTransferState.self,
            bufferingPolicy: .bufferingNewest(1),
        )
        storage.withLock { storage in
            storage.subscribers[key, default: [:]][id] = continuation
            continuation.yield(storage.active[key] ?? initial)
        }
        continuation.onTermination = { [weak self] _ in
            self?.storage.withLock { storage in
                storage.subscribers[key]?[id] = nil
                if storage.subscribers[key]?.isEmpty == true {
                    storage.subscribers[key] = nil
                }
            }
        }
        return stream
    }
    
    func update(_ key: AttachmentID, state: AttachmentTransferState) {
        storage.withLock { storage in
            storage.active[key] = state
            storage.subscribers[key]?.values.forEach { $0.yield(state) }
        }
    }
    
    func progress(_ key: AttachmentID, direction: MessagingEvent.AttachmentTransferDirection, value: Double) {
        storage.withLock { storage in
            let state: AttachmentTransferState
            switch (storage.active[key], direction) {
            case (.uploading, .upload):
                state = .uploading(progress: value)
            case (.downloading, .download):
                state = .downloading(progress: value)
            default:
                return
            }
            storage.active[key] = state
            storage.subscribers[key]?.values.forEach { $0.yield(state) }
        }
    }
    
    func finish(_ key: AttachmentID, state: AttachmentTransferState) {
        storage.withLock { storage in
            storage.active[key] = nil
            storage.subscribers[key]?.values.forEach { $0.yield(state) }
        }
    }
    
    func cancelTranscript(_ transcriptID: String) {
        let keys = storage.withLock { $0.active.keys.filter { $0.transcriptID == transcriptID } }
        for key in keys {
            finish(key, state: .cancelled)
        }
    }
    
    func stop() {
        let subscriptions = storage.withLock { storage in
            let subscriptions = storage.subscribers
            storage = Storage()
            return subscriptions
        }
        for callbacks in subscriptions.values {
            callbacks.values.forEach { $0.finish() }
        }
    }
    
}
