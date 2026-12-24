import Darwin
import Foundation
import os

public enum ProcessLockMode: String, Sendable, Equatable, Codable {
    case shared
    case exclusive
}

public enum ProcessLockError: Error, Equatable, Sendable {
    case protectedDataUnavailable
    case timedOut
    case cancelled
    case parentDirectoryCreationFailed(String)
    case openFailed(errno: Int32, message: String)
    case lockOperationFailed(errno: Int32, message: String)
}

public struct ProcessLockMetadata: Sendable, Equatable, Codable {
    
    public let pid: Int32
    public let profile: ProcessProfile
    public let acquiredAt: Date
    
    public init(pid: Int32, profile: ProcessProfile, acquiredAt: Date) {
        self.pid = pid
        self.profile = profile
        self.acquiredAt = acquiredAt
    }
    
}

public final class ProcessLockHandle: Sendable {
    
    public let fileURL: URL
    public let metadata: ProcessLockMetadata
    
    private let descriptorState: OSAllocatedUnfairLock<Int32?>
    private let releaseNotification: DarwinNotificationName
    private let releaseRegistry: @Sendable () -> Void
    
    public var isHeld: Bool {
        descriptorState.withLock { $0 != nil }
    }
    
    init(
        fileURL: URL,
        descriptor: Int32,
        metadata: ProcessLockMetadata,
        releaseNotification: DarwinNotificationName,
        releaseRegistry: @escaping @Sendable () -> Void,
    ) {
        self.fileURL = fileURL
        self.metadata = metadata
        self.descriptorState = OSAllocatedUnfairLock(initialState: descriptor)
        self.releaseNotification = releaseNotification
        self.releaseRegistry = releaseRegistry
    }
    
    deinit {
        release()
    }
    
    public func release() {
        let descriptor: Int32? = descriptorState.withLock { state in
            let current = state
            state = nil
            return current
        }
        guard let descriptor else {
            return
        }
        // Close releases the kernel O_EXLOCK advisory lock without unlinking the file.
        _ = Darwin.close(descriptor)
        releaseRegistry()
        DarwinNotificationCenter.shared.post(releaseNotification)
    }
    
}

public struct ProcessExclusiveLock: Sendable {
    
    private static let activePaths = OSAllocatedUnfairLock(initialState: Set<String>())
    
    public let fileURL: URL
    public let releaseNotification: DarwinNotificationName
    
    public init(
        fileURL: URL,
        releaseNotification: DarwinNotificationName,
    ) {
        self.fileURL = fileURL
        self.releaseNotification = releaseNotification
    }
    
    public init(fileURL: URL) {
        self.fileURL = fileURL
        self.releaseNotification = .processLockReleased
    }
    
    public init(container: AppGroupContainer) {
        self.fileURL = container.runtimeLockURL
        self.releaseNotification = .processLockReleased
    }
    
    public func tryAcquire(owner: ProcessProfile) throws(ProcessLockError) -> ProcessLockHandle? {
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
        
        let reservedInProcess: Bool = Self.activePaths.withLock { paths in
            if paths.contains(canonicalPath) {
                return false
            }
            paths.insert(canonicalPath)
            return true
        }
        guard reservedInProcess else {
            return nil
        }
        
        let flags = O_CREAT | O_RDWR | O_CLOEXEC | O_EXLOCK | O_NONBLOCK
        let descriptor = Darwin.open(canonicalPath, flags, mode_t(0o600))
        if descriptor < 0 {
            let code = errno
            Self.activePaths.withLock { paths in
                _ = paths.remove(canonicalPath)
            }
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
        if let encoded = try? JSONEncoder.default.encode(metadata) {
            _ = ftruncate(descriptor, 0)
            encoded.withUnsafeBytes { rawBuffer in
                guard let baseAddress = rawBuffer.baseAddress, !rawBuffer.isEmpty else {
                    return
                }
                _ = pwrite(descriptor, baseAddress, rawBuffer.count, 0)
            }
        }
        
        return ProcessLockHandle(
            fileURL: fileURL,
            descriptor: descriptor,
            metadata: metadata,
            releaseNotification: releaseNotification,
            releaseRegistry: {
                Self.activePaths.withLock { paths in
                    _ = paths.remove(canonicalPath)
                }
            },
        )
    }
    
    public func acquire(
        owner: ProcessProfile,
        timeout: Duration,
        pollInterval: Duration,
    ) async throws(ProcessLockError) -> ProcessLockHandle {
        if let handle = try tryAcquire(owner: owner) {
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
