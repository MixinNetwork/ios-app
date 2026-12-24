import Foundation
import os

public final class ProcessRuntimeLockHandle: Sendable {
    
    private struct Storage {
        var storageHandle: ProcessReadWriteLockHandle?
        var runtimeHandle: ProcessLockHandle?
        var isReleased = false
    }
    
    public let owner: ProcessProfile
    
    private let storageLock: ProcessReadWriteLock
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
        owner: ProcessProfile,
        storageLock: ProcessReadWriteLock,
        storageHandle: ProcessReadWriteLockHandle,
        runtimeHandle: ProcessLockHandle,
    ) {
        self.owner = owner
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
        let handles: (runtime: ProcessLockHandle?, storage: ProcessReadWriteLockHandle?) = storage.withLock { current in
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
    public func upgradeStorageToExclusive(
        timeout: Duration,
        pollInterval: Duration,
        onContention: @Sendable () -> Void,
    ) async throws(ProcessLockError) {
        enum UpgradePlan {
            case alreadyExclusive
            case released
            case detachShared(ProcessReadWriteLockHandle)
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
        let previousShared: ProcessReadWriteLockHandle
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
        
        let exclusiveHandle: ProcessReadWriteLockHandle
        do throws(ProcessLockError) {
            if let immediate = try storageLock.tryAcquire(mode: .exclusive, owner: owner) {
                exclusiveHandle = immediate
            } else {
                onContention()
                exclusiveHandle = try await storageLock.acquire(
                    mode: .exclusive,
                    owner: owner,
                    timeout: timeout,
                    pollInterval: pollInterval,
                )
            }
        } catch {
            let shouldRestoreShared: Bool = storage.withLock { current in
                !current.isReleased && current.runtimeHandle?.isHeld == true
            }
            if shouldRestoreShared {
                if let restored = try? storageLock.tryAcquire(mode: .shared, owner: owner) {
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
    
    /// Atomically downgrades `storage-access.lock` from `.exclusive` back to `.shared`.
    public func downgradeStorageToShared() throws(ProcessLockError) {
        let storageHandle: ProcessReadWriteLockHandle? = storage.withLock { current in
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

/// Composite lock coordinating `storage-access.lock` (RW) and `runtime-owner.lock` (exclusive)
/// under a strict global lock order: acquire storage first, runtime second; release in reverse.
public struct ProcessRuntimeLock: Sendable {
    
    public let storageLock: ProcessReadWriteLock
    public let runtimeLock: ProcessExclusiveLock
    
    public init(container: AppGroupContainer) {
        self.storageLock = ProcessReadWriteLock(storageAccessIn: container)
        self.runtimeLock = ProcessExclusiveLock(container: container)
    }
    
    public init(
        storageLock: ProcessReadWriteLock,
        runtimeLock: ProcessExclusiveLock,
    ) {
        self.storageLock = storageLock
        self.runtimeLock = runtimeLock
    }
    
    /// Acquires shared storage access + exclusive runtime ownership without blocking.
    /// Releases the shared storage lock immediately if runtime ownership is busy.
    public func tryAcquire(
        owner: ProcessProfile,
    ) throws(ProcessLockError) -> ProcessRuntimeLockHandle? {
        guard let storageHandle = try storageLock.tryAcquire(mode: .shared, owner: owner) else {
            return nil
        }
        do throws(ProcessLockError) {
            guard let runtimeHandle = try runtimeLock.tryAcquire(owner: owner) else {
                storageHandle.release()
                return nil
            }
            return ProcessRuntimeLockHandle(
                owner: owner,
                storageLock: storageLock,
                storageHandle: storageHandle,
                runtimeHandle: runtimeHandle,
            )
        } catch {
            storageHandle.release()
            throw error
        }
    }
    
    /// Acquires shared storage access only (without runtime ownership), for concurrent `mixin.db` access
    /// when another process already owns the active messaging runtime.
    public func tryAcquireSharedStorage(
        owner: ProcessProfile,
    ) throws(ProcessLockError) -> ProcessReadWriteLockHandle? {
        try storageLock.tryAcquire(mode: .shared, owner: owner)
    }
    
    /// Waits without holding any kernel lock until both shared storage access and exclusive runtime ownership
    /// can be acquired together.
    public func acquire(
        owner: ProcessProfile,
        timeout: Duration,
        pollInterval: Duration,
    ) async throws(ProcessLockError) -> ProcessRuntimeLockHandle {
        if let handle = try tryAcquire(owner: owner) {
            return handle
        }
        
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        let effectivePollInterval = pollInterval > .zero ? pollInterval : .milliseconds(50)
        
        let signal = ProcessLockWakeupSignal()
        let storageObserver = DarwinNotificationCenter.shared.observe(
            storageLock.releaseNotification,
        ) {
            signal.signal()
        }
        let runtimeObserver = DarwinNotificationCenter.shared.observe(
            runtimeLock.releaseNotification,
        ) {
            signal.signal()
        }
        defer {
            storageObserver.cancel()
            runtimeObserver.cancel()
        }
        
        // Re-check immediately after registering observers to avoid missed wakeup notifications.
        if let handle = try tryAcquire(owner: owner) {
            return handle
        }
        
        while true {
            if Task.isCancelled {
                throw .cancelled
            }
            let now = clock.now
            if now >= deadline {
                throw .timedOut
            }
            let remaining = now.duration(to: deadline)
            let waitDuration = remaining < effectivePollInterval ? remaining : effectivePollInterval
            await signal.wait(duration: waitDuration)
            if Task.isCancelled {
                throw .cancelled
            }
            if let handle = try tryAcquire(owner: owner) {
                return handle
            }
        }
    }
    
}
