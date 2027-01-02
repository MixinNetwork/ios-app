import Foundation
import os

final class ProcessLockWakeupSignal: Sendable {
    
    private struct Storage {
        var signaled = false
        var continuation: CheckedContinuation<Void, Never>?
    }
    
    private let storage = OSAllocatedUnfairLock(initialState: Storage())
    
    func signal() {
        let continuation: CheckedContinuation<Void, Never>? = storage.withLock { state in
            if let existing = state.continuation {
                state.continuation = nil
                return existing
            }
            state.signaled = true
            return nil
        }
        continuation?.resume()
    }
    
    func wait(duration: Duration) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation in
                        let shouldResumeImmediately: Bool = self.storage.withLock { state in
                            if state.signaled || Task.isCancelled {
                                state.signaled = false
                                return true
                            }
                            state.continuation = continuation
                            return false
                        }
                        if shouldResumeImmediately {
                            continuation.resume()
                        }
                    }
                } onCancel: {
                    let continuation: CheckedContinuation<Void, Never>? = self.storage.withLock { state in
                        let existing = state.continuation
                        state.continuation = nil
                        return existing
                    }
                    continuation?.resume()
                }
            }
            group.addTask {
                try? await Task.sleep(for: duration)
            }
            _ = await group.next()
            group.cancelAll()
        }
    }
    
}
