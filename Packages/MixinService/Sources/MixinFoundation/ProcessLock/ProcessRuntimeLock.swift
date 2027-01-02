import Foundation
import os

public final class ProcessRuntimeLockHandle: Sendable {
    
    private struct Storage {
        var storageHandle: ProcessLockHandle?
        var runtimeHandle: ProcessLockHandle?
        var isReleased = false
    }
    
    private let storageLock: ProcessLock
    private let storage: OSAllocatedUnfairLock<Storage>
    
    public var isHeld: Bool {
        storage.withLock { current in
            !current.isReleased
                && current.runtimeHandle?.isHeld == true
                && current.storageHandle?.isHeld == true
        }
    }
    
    public var storageMode: ProcessLockMode? {
        storage.withLock { current in
            guard !current.isReleased else {
                return nil
            }
            return current.storageHandle?.mode
        }
    }
    
    init(
        storageLock: ProcessLock,
        storageHandle: ProcessLockHandle,
        runtimeHandle: ProcessLockHandle,
    ) {
        self.storageLock = storageLock
        self.storage = OSAllocatedUnfairLock(
            initialState: Storage(
                storageHandle: storageHandle,
                runtimeHandle: runtimeHandle,
                isReleased: false,
            ),
        )
    }
    
    deinit {
        release()
    }
    
    /// Releases in reverse acquisition order: `runtime-owner.lock` first, then `storage-access.lock`.
    public func release() {
        let handles: (runtime: ProcessLockHandle?, storage: ProcessLockHandle?) = storage.withLock { current in
            current.isReleased = true
            let runtime = current.runtimeHandle
            let storage = current.storageHandle
            current.runtimeHandle = nil
            current.storageHandle = nil
            return (runtime, storage)
        }
        handles.runtime?.release()
        handles.storage?.release()
    }
    
    /// Upgrades `storage-access.lock` from `.shared` to `.exclusive` while keeping `runtime-owner.lock` held.
    /// If another process holds `.shared`, invokes `onContention` and waits up to `timeout`.
    /// On failure, restores `.shared` storage access when possible (or releases the runtime handle if impossible).
    ///
    /// No storage lock is held while waiting, so `isHeld` is `false` and `storageMode` is `nil` until this returns.
    public func upgradeStorageToExclusive(
        timeout: Duration,
        pollInterval: Duration,
        onContention: @Sendable () -> Void,
    ) async throws(ProcessLockError) {
        enum UpgradePlan {
            case alreadyExclusive
            case released
            case detachShared(ProcessLockHandle)
        }
        let plan: UpgradePlan = storage.withLock { current in
            guard !current.isReleased, current.runtimeHandle?.isHeld == true else {
                return .released
            }
            guard let existing = current.storageHandle, existing.isHeld else {
                return .released
            }
            if existing.mode == .exclusive {
                return .alreadyExclusive
            }
            current.storageHandle = nil
            return .detachShared(existing)
        }
        let previousShared: ProcessLockHandle
        switch plan {
        case .alreadyExclusive:
            return
        case .released:
            throw .cancelled
        case let .detachShared(handle):
            previousShared = handle
        }
        
        // Release the shared descriptor before requesting exclusive to avoid self-contention
        // and Darwin flock upgrade semantics where failed LOCK_EX drops LOCK_SH.
        previousShared.release()
        
        let exclusiveHandle: ProcessLockHandle
        do throws(ProcessLockError) {
            if let immediate = try storageLock.tryAcquire(mode: .exclusive) {
                exclusiveHandle = immediate
            } else {
                onContention()
                exclusiveHandle = try await storageLock.acquire(
                    mode: .exclusive,
                    timeout: timeout,
                    pollInterval: pollInterval,
                )
            }
        } catch {
            let shouldRestoreShared: Bool = storage.withLock { current in
                !current.isReleased && current.runtimeHandle?.isHeld == true
            }
            if shouldRestoreShared {
                if let restored = try? storageLock.tryAcquire(mode: .shared) {
                    let accepted: Bool = storage.withLock { current in
                        guard !current.isReleased, current.runtimeHandle?.isHeld == true else {
                            return false
                        }
                        current.storageHandle = restored
                        return true
                    }
                    if !accepted {
                        restored.release()
                    }
                } else {
                    release()
                }
            }
            throw error
        }
        
        let accepted: Bool = storage.withLock { current in
            guard !current.isReleased, current.runtimeHandle?.isHeld == true else {
                return false
            }
            current.storageHandle = exclusiveHandle
            return true
        }
        if !accepted {
            exclusiveHandle.release()
            throw .cancelled
        }
    }
    
    /// Downgrades `storage-access.lock` from `.exclusive` back to `.shared`.
    public func downgradeStorageToShared() throws(ProcessLockError) {
        let storageHandle: ProcessLockHandle? = storage.withLock { current in
            guard !current.isReleased else {
                return nil
            }
            return current.storageHandle
        }
        guard let storageHandle else {
            throw .cancelled
        }
        try storageHandle.downgradeToShared()
    }
    
}

/// Composite lock coordinating `storage-access.lock` (shared or exclusive) and `runtime-owner.lock`
/// (always exclusive) under a strict global lock order: acquire storage first, runtime second;
/// release in reverse.
public struct ProcessRuntimeLock: Sendable {
    
    private let storageLock: ProcessLock
    private let runtimeLock: ProcessLock
    
    public init(container: AppGroupContainer) {
        self.storageLock = ProcessLock(
            fileURL: container.storageAccessLockURL,
            releaseNotification: .storageLockReleased,
        )
        self.runtimeLock = ProcessLock(
            fileURL: container.runtimeLockURL,
            releaseNotification: .processLockReleased,
        )
    }
    
    init(
        storageLock: ProcessLock,
        runtimeLock: ProcessLock,
    ) {
        self.storageLock = storageLock
        self.runtimeLock = runtimeLock
    }
    
    /// Acquires shared storage access + exclusive runtime ownership without blocking.
    /// Releases the shared storage lock immediately if runtime ownership is busy.
    public func tryAcquire() throws(ProcessLockError) -> ProcessRuntimeLockHandle? {
        switch try attemptAcquire() {
        case let .acquired(handle):
            handle
        case .busy:
            nil
        }
    }
    
    /// Acquires shared storage access only (without runtime ownership), for concurrent `mixin.db` access
    /// when another process already owns the active messaging runtime.
    public func tryAcquireSharedStorage() throws(ProcessLockError) -> ProcessLockHandle? {
        try storageLock.tryAcquire(mode: .shared)
    }
    
    /// Waits without holding any kernel lock until both shared storage access and exclusive runtime ownership
    /// can be acquired together.
    public func acquire(
        timeout: Duration,
        pollInterval: Duration,
    ) async throws(ProcessLockError) -> ProcessRuntimeLockHandle {
        try await ProcessLock.retry(
            observing: [storageLock.releaseNotification, runtimeLock.releaseNotification],
            timeout: timeout,
            pollInterval: pollInterval,
        ) { () throws(ProcessLockError) -> ProcessLock.Attempt<ProcessRuntimeLockHandle> in
            try attemptAcquire()
        }
    }
    
    private func attemptAcquire() throws(ProcessLockError) -> ProcessLock.Attempt<ProcessRuntimeLockHandle> {
        guard let storageHandle = try storageLock.tryAcquire(mode: .shared) else {
            return .busy(storageLock.releaseNotification)
        }
        do throws(ProcessLockError) {
            guard let runtimeHandle = try runtimeLock.tryAcquire(mode: .exclusive) else {
                storageHandle.release()
                return .busy(runtimeLock.releaseNotification)
            }
            let handle = ProcessRuntimeLockHandle(
                storageLock: storageLock,
                storageHandle: storageHandle,
                runtimeHandle: runtimeHandle,
            )
            return .acquired(handle)
        } catch {
            storageHandle.release()
            throw error
        }
    }
    
}
