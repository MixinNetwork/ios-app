import Darwin
import Foundation

public enum ProcessLockMode: Sendable, Equatable {
    case shared
    case exclusive
}

public enum ProcessLockError: Error, Equatable, Sendable {
    case protectedDataUnavailable
    case timedOut
    /// The waiting task was cancelled, or the handle being operated on has already been released.
    case cancelled
    case parentDirectoryCreationFailed(String)
    case openFailed(errno: Int32, message: String)
    case lockOperationFailed(errno: Int32, message: String)
}

/// A `flock` advisory lock on a file in the App Group container.
///
/// Each acquisition opens its own file description, so the kernel arbitrates between holders
/// within a process in the same way as between processes.
public struct ProcessLock: Sendable {
    
    enum Attempt<Value> {
        case acquired(Value)
        /// Carries the release notification of the lock that's held by someone else.
        case busy(DarwinNotificationName)
    }
    
    public let fileURL: URL
    public let releaseNotification: DarwinNotificationName
    
    public init(
        fileURL: URL,
        releaseNotification: DarwinNotificationName,
    ) {
        self.fileURL = fileURL
        self.releaseNotification = releaseNotification
    }
    
    /// Acquires the lock without blocking. Returns `nil` if it's held in a conflicting mode.
    public func tryAcquire(mode: ProcessLockMode) throws(ProcessLockError) -> ProcessLockHandle? {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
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
        
        let lockFlag: Int32 = switch mode {
        case .shared:
            O_SHLOCK
        case .exclusive:
            O_EXLOCK
        }
        let flags = O_CREAT | O_RDWR | O_CLOEXEC | O_NONBLOCK | lockFlag
        let descriptor = Darwin.open(fileURL.path, flags, mode_t(0o600))
        guard descriptor >= 0 else {
            let code = errno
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
        
        return ProcessLockHandle(
            descriptor: descriptor,
            mode: mode,
            releaseNotification: releaseNotification,
        )
    }
    
    public func acquire(
        mode: ProcessLockMode,
        timeout: Duration,
        pollInterval: Duration,
    ) async throws(ProcessLockError) -> ProcessLockHandle {
        try await Self.retry(
            observing: [releaseNotification],
            timeout: timeout,
            pollInterval: pollInterval,
        ) { () throws(ProcessLockError) -> Attempt<ProcessLockHandle> in
            if let handle = try tryAcquire(mode: mode) {
                .acquired(handle)
            } else {
                .busy(releaseNotification)
            }
        }
    }
    
    /// Calls `attempt` until it acquires, sleeping in between until the busy lock posts its release
    /// notification or `pollInterval` elapses. Polling covers holders that exit without posting,
    /// such as a process killed by the system.
    ///
    /// `notifications` must contain every name that `attempt` may report as busy. Only the busy one
    /// ends a sleep, because a failed attempt may itself release, and post for, the other locks.
    static func retry<Value>(
        observing notifications: [DarwinNotificationName],
        timeout: Duration,
        pollInterval: Duration,
        attempt: () throws(ProcessLockError) -> Attempt<Value>,
    ) async throws(ProcessLockError) -> Value {
        if case let .acquired(value) = try attempt() {
            return value
        }
        
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        let effectivePollInterval = pollInterval > .zero ? pollInterval : .milliseconds(50)
        
        var signals: [DarwinNotificationName: ProcessLockWakeupSignal] = [:]
        var observerTokens: [DarwinNotificationToken] = []
        for name in notifications {
            let signal = ProcessLockWakeupSignal()
            signals[name] = signal
            observerTokens.append(DarwinNotificationCenter.shared.observe(name) {
                signal.signal()
            })
        }
        defer {
            for token in observerTokens {
                token.cancel()
            }
        }
        
        while true {
            // The first pass attempts again right after registering the observers, to avoid missing
            // a notification.
            let busyNotification: DarwinNotificationName
            switch try attempt() {
            case let .acquired(value):
                return value
            case let .busy(name):
                busyNotification = name
            }
            if Task.isCancelled {
                throw .cancelled
            }
            let now = clock.now
            if now >= deadline {
                throw .timedOut
            }
            await signals[busyNotification]!.wait(
                duration: min(now.duration(to: deadline), effectivePollInterval),
            )
            if Task.isCancelled {
                throw .cancelled
            }
        }
    }
    
}
