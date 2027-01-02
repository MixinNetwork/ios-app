import Foundation

public protocol LifecycleInterruptibleError: Error {
    var isLifecycleInterruption: Bool { get }
}

public enum MixinClientError: Error, Sendable, Equatable {
    case containerUnavailable(AppGroupContainerError)
    case processLock(ProcessLockError)
    case protectedDataUnavailable
    case migrationRequiredInMainApp
    case requiresUpdate
    case clientInactive
    case clientInvalidated
    case notSignedIn
    case alreadySignedIn
    case auth(AuthError)
    case storage(StorageError)
    case crypto(SignalProtocolError)
    case http(HTTPClient.HTTPClientError)
    case messaging(MessagingEngineError)
    case lifecycleInterrupted
}

public enum ExtensionDegradedReason: Sendable, Equatable {
    case requiresUpdate
    case clockSkewed
    case lockBusy
    case protectedDataUnavailable
    case signedOut
    case migrationRequiredInMainApp
    case preemptedByMainApp
    case timedOut
    case cancelled
    case failed(MixinClientError)
}

extension MixinClientError {
    
    public static func isLifecycleInterruption(_ error: any Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let interruptible = error as? any LifecycleInterruptibleError {
            return interruptible.isLifecycleInterruption
        }
        if let clientError = error as? MixinClientError {
            switch clientError {
            case .lifecycleInterrupted, .clientInvalidated, .clientInactive, .requiresUpdate:
                return true
            case let .storage(storageError):
                return MessagingEngineError.isLifecycleInterruption(storageError)
            case let .auth(authError):
                return authError == .sessionInactive
            case let .messaging(messagingError):
                return MessagingEngineError.isLifecycleInterruption(messagingError)
            case let .http(httpError):
                return MessagingEngineError.isLifecycleInterruption(httpError)
            default:
                return false
            }
        }
        if error is ExclusiveLease.RevokedError {
            return true
        }
        return MessagingEngineError.isLifecycleInterruption(error)
    }
    
    init(_ error: AuthError) {
        self = switch error {
        case .protectedDataUnavailable:
            .protectedDataUnavailable
        case .sessionInactive:
            .lifecycleInterrupted
        case .alreadySignedIn:
            .alreadySignedIn
        case .missingCredentials:
            .notSignedIn
        default:
            .auth(error)
        }
    }
    
    init(_ error: StorageError) {
        self = switch error {
        case .protectedDataUnavailable:
            .protectedDataUnavailable
        case .migrationRequiredInMainApp:
            .migrationRequiredInMainApp
        case .sessionClosed, .databaseSuspended:
            .lifecycleInterrupted
        default:
            .storage(error)
        }
    }
    
    init(_ error: ProcessLockError) {
        self = switch error {
        case .protectedDataUnavailable:
            .protectedDataUnavailable
        case .cancelled:
            .lifecycleInterrupted
        default:
            .processLock(error)
        }
    }
    
}

extension ExtensionDegradedReason {
    
    init(_ error: MixinClientError) {
        self = switch error {
        case .protectedDataUnavailable:
            .protectedDataUnavailable
        case .migrationRequiredInMainApp:
            .migrationRequiredInMainApp
        case .requiresUpdate:
            .requiresUpdate
        case .notSignedIn:
            .signedOut
        case .lifecycleInterrupted, .clientInvalidated:
            .cancelled
        case let .processLock(lockError):
            switch lockError {
            case .timedOut:
                .lockBusy
            case .protectedDataUnavailable:
                .protectedDataUnavailable
            case .cancelled:
                .cancelled
            default:
                .failed(error)
            }
        default:
            .failed(error)
        }
    }
    
}
