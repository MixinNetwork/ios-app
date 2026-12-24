import Darwin
import Foundation
import os

// `struct flock` in <sys/fcntl.h> shadows `int flock(int, int)` in the Darwin Swift overlay.
@_silgen_name("flock")
private func darwinFlock(_ descriptor: Int32, _ operation: Int32) -> Int32

public final class ProcessReadWriteLockHandle: Sendable {
    
    private struct DescriptorState {
        var descriptor: Int32?
        var mode: ProcessLockMode
    }
    
    public let fileURL: URL
    public let metadata: ProcessLockMetadata
    
    private let descriptorState: OSAllocatedUnfairLock<DescriptorState>
    private let releaseNotification: DarwinNotificationName
    private let onDowngradeToShared: @Sendable () -> Void
    private let onRelease: @Sendable (ProcessLockMode) -> Void
    
    public var isHeld: Bool {
        descriptorState.withLock { $0.descriptor != nil }
    }
    
    public var mode: ProcessLockMode {
        descriptorState.withLock { $0.mode }
    }
    
    init(
        fileURL: URL,
        descriptor: Int32,
        mode: ProcessLockMode,
        metadata: ProcessLockMetadata,
        releaseNotification: DarwinNotificationName,
        onDowngradeToShared: @escaping @Sendable () -> Void,
        onRelease: @escaping @Sendable (ProcessLockMode) -> Void,
    ) {
        self.fileURL = fileURL
        self.metadata = metadata
        self.descriptorState = OSAllocatedUnfairLock(
            initialState: DescriptorState(descriptor: descriptor, mode: mode),
        )
        self.releaseNotification = releaseNotification
        self.onDowngradeToShared = onDowngradeToShared
        self.onRelease = onRelease
    }
    
    deinit {
        release()
    }
    
    /// Atomically downgrades an exclusive lock (`LOCK_EX`) to a shared lock (`LOCK_SH`).
    /// No-op if the handle already holds a shared lock.
    public func downgradeToShared() throws(ProcessLockError) {
        let downgradeResult: Result<Bool, ProcessLockError> = descriptorState.withLock { state in
            guard let descriptor = state.descriptor else {
                return .failure(.cancelled)
            }
            guard state.mode == .exclusive else {
                return .success(false)
            }
            let result = darwinFlock(descriptor, LOCK_SH | LOCK_NB)
            guard result == 0 else {
                let code = errno
                let message = String(cString: strerror(code))
                return .failure(.lockOperationFailed(errno: code, message: message))
            }
            state.mode = .shared
            onDowngradeToShared()
            return .success(true)
        }
        switch downgradeResult {
        case let .success(didDowngrade):
            if didDowngrade {
                DarwinNotificationCenter.shared.post(releaseNotification)
            }
        case let .failure(error):
            throw error
        }
    }
    
    public func release() {
        let released: (descriptor: Int32, mode: ProcessLockMode)? = descriptorState.withLock { state in
            guard let descriptor = state.descriptor else {
                return nil
            }
            let mode = state.mode
            state.descriptor = nil
            return (descriptor, mode)
        }
        guard let released else {
            return
        }
        // Close releases this open file description's flock advisory lock without unlinking the file.
        _ = Darwin.close(released.descriptor)
        onRelease(released.mode)
        DarwinNotificationCenter.shared.post(releaseNotification)
    }
    
}

public struct ProcessReadWriteLock: Sendable {
    
    private struct InProcessHolders {
        var sharedCount = 0
        var hasExclusive = false
    }
    
    private static let activePaths = OSAllocatedUnfairLock(initialState: [String: InProcessHolders]())
    
    public let fileURL: URL
    public let releaseNotification: DarwinNotificationName
    
    public init(
        fileURL: URL,
        releaseNotification: DarwinNotificationName,
    ) {
        self.fileURL = fileURL
        self.releaseNotification = releaseNotification
    }
    
    public init(storageAccessIn container: AppGroupContainer) {
        self.fileURL = container.storageAccessLockURL
        self.releaseNotification = .storageLockReleased
    }
    
    public func tryAcquire(
        mode: ProcessLockMode,
        owner: ProcessProfile,
    ) throws(ProcessLockError) -> ProcessReadWriteLockHandle? {
        let canonicalPath = fileURL.standardizedFileURL.path
        let parentURL = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: parentURL,
                withIntermediateDirectories: true,
                attributes: nil,
            )
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteNoPermissionError {
                throw .protectedDataUnavailable
            }
            if nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(EPERM) || nsError.code == Int(EACCES)) {
                throw .protectedDataUnavailable
            }
            throw .parentDirectoryCreationFailed(nsError.localizedDescription)
        }
        
        let reservedInProcess: Bool = Self.activePaths.withLock { table in
            var entry = table[canonicalPath] ?? InProcessHolders()
            switch mode {
            case .shared:
                guard !entry.hasExclusive else {
                    return false
                }
                entry.sharedCount += 1
                table[canonicalPath] = entry
                return true
            case .exclusive:
                guard !entry.hasExclusive && entry.sharedCount == 0 else {
                    return false
                }
                entry.hasExclusive = true
                table[canonicalPath] = entry
                return true
            }
        }
        guard reservedInProcess else {
            return nil
        }
        
        let lockFlag: Int32 = switch mode {
        case .shared:
            O_SHLOCK
        case .exclusive:
            O_EXLOCK
        }
        let flags = O_CREAT | O_RDWR | O_CLOEXEC | O_NONBLOCK | lockFlag
        let descriptor = Darwin.open(canonicalPath, flags, mode_t(0o600))
        if descriptor < 0 {
            let code = errno
            Self.releaseInProcessReservation(canonicalPath: canonicalPath, mode: mode)
            switch code {
            case EWOULDBLOCK, EAGAIN:
                return nil
            case EPERM, EACCES:
                throw .protectedDataUnavailable
            default:
                let message = String(cString: strerror(code))
                throw .openFailed(errno: code, message: message)
            }
        }
        
        let metadata = ProcessLockMetadata(
            pid: getpid(),
            profile: owner,
            acquiredAt: Date(),
        )
        // Only write metadata under exclusive ownership to avoid concurrent truncations under shared locks.
        if mode == .exclusive, let encoded = try? JSONEncoder.default.encode(metadata) {
            _ = ftruncate(descriptor, 0)
            encoded.withUnsafeBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress, !rawBuffer.isEmpty else {
                    return
                }
                _ = pwrite(descriptor, baseAddress, rawBuffer.count, 0)
            }
        }
        
        return ProcessReadWriteLockHandle(
            fileURL: fileURL,
            descriptor: descriptor,
            mode: mode,
            metadata: metadata,
            releaseNotification: releaseNotification,
            onDowngradeToShared: {
                Self.activePaths.withLock { table in
                    var entry = table[canonicalPath] ?? InProcessHolders()
                    entry.hasExclusive = false
                    entry.sharedCount += 1
                    table[canonicalPath] = entry
                }
            },
            onRelease: { releasedMode in
                Self.releaseInProcessReservation(
                    canonicalPath: canonicalPath,
                    mode: releasedMode,
                )
            },
        )
    }
    
    public func acquire(
        mode: ProcessLockMode,
        owner: ProcessProfile,
        timeout: Duration,
        pollInterval: Duration,
    ) async throws(ProcessLockError) -> ProcessReadWriteLockHandle {
        if let handle = try tryAcquire(mode: mode, owner: owner) {
            return handle
        }
        
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        let effectivePollInterval = pollInterval > .zero ? pollInterval : .milliseconds(50)
        
        let signal = ProcessLockWakeupSignal()
        let observerToken = DarwinNotificationCenter.shared.observe(releaseNotification) {
            signal.signal()
        }
        defer {
            observerToken.cancel()
        }
        
        // Re-check immediately after registering the observer to avoid missed wakeup notifications.
        if let handle = try tryAcquire(mode: mode, owner: owner) {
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
            if let handle = try tryAcquire(mode: mode, owner: owner) {
                return handle
            }
        }
    }
    
    private static func releaseInProcessReservation(
        canonicalPath: String,
        mode: ProcessLockMode,
    ) {
        activePaths.withLock { table in
            guard var entry = table[canonicalPath] else {
                return
            }
            switch mode {
            case .shared:
                entry.sharedCount = max(0, entry.sharedCount - 1)
            case .exclusive:
                entry.hasExclusive = false
            }
            if entry.sharedCount == 0 && !entry.hasExclusive {
                table.removeValue(forKey: canonicalPath)
            } else {
                table[canonicalPath] = entry
            }
        }
    }
    
}
