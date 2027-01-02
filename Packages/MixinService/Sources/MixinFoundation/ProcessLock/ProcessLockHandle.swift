import Darwin
import Foundation
import os

// `struct flock` in <sys/fcntl.h> shadows `int flock(int, int)` in the Darwin Swift overlay.
@_silgen_name("flock")
private func darwinFlock(_ descriptor: Int32, _ operation: Int32) -> Int32

public final class ProcessLockHandle: Sendable {
    
    private struct DescriptorState {
        var descriptor: Int32?
        var mode: ProcessLockMode
    }
    
    private let descriptorState: OSAllocatedUnfairLock<DescriptorState>
    private let releaseNotification: DarwinNotificationName
    
    public var isHeld: Bool {
        descriptorState.withLock { $0.descriptor != nil }
    }
    
    public var mode: ProcessLockMode {
        descriptorState.withLock { $0.mode }
    }
    
    init(
        descriptor: Int32,
        mode: ProcessLockMode,
        releaseNotification: DarwinNotificationName,
    ) {
        self.descriptorState = OSAllocatedUnfairLock(
            initialState: DescriptorState(descriptor: descriptor, mode: mode),
        )
        self.releaseNotification = releaseNotification
    }
    
    deinit {
        release()
    }
    
    /// Converts an exclusive lock into a shared one. No-op if the lock is already shared.
    ///
    /// `flock` doesn't promise an atomic conversion: another process may take the lock in between,
    /// in which case this throws. The descriptor then stays open, so that a lock which may still be
    /// held isn't given up before the caller closes what it protects. Callers must treat the lock as
    /// lost, and release the handle once that's done.
    public func downgradeToShared() throws(ProcessLockError) {
        let result: Result<Bool, ProcessLockError> = descriptorState.withLock { state in
            guard let descriptor = state.descriptor else {
                return .failure(.cancelled)
            }
            guard state.mode == .exclusive else {
                return .success(false)
            }
            guard darwinFlock(descriptor, LOCK_SH | LOCK_NB) == 0 else {
                let code = errno
                let message = String(cString: strerror(code))
                return .failure(.lockOperationFailed(errno: code, message: message))
            }
            state.mode = .shared
            return .success(true)
        }
        if try result.get() {
            DarwinNotificationCenter.shared.post(releaseNotification)
        }
    }
    
    public func release() {
        let descriptor: Int32? = descriptorState.withLock { state in
            let current = state.descriptor
            state.descriptor = nil
            return current
        }
        guard let descriptor else {
            return
        }
        // Closing releases the advisory lock without unlinking the file.
        _ = Darwin.close(descriptor)
        DarwinNotificationCenter.shared.post(releaseNotification)
    }
    
}
