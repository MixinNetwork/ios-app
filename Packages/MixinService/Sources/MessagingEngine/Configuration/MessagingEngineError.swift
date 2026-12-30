import Foundation
import MessagingCrypto
import MixinAuth
import MixinStorage
import MixinTransport

public enum MessagingEngineError: Error, Sendable, Equatable {
    
    case lifecycleInterrupted
    case capabilityDisabled(MessagingCapabilities)
    case invalidConversation(String)
    case invalidMessage(String)
    case transportUnavailable
    case encodingFailed
    case storage(StorageError)
    case http(HTTPClient.HTTPClientError)
    case attachmentTransfer(AttachmentTransferError)
    case webSocket(WebSocketClient.RequestError)
    case crypto(SignalProtocolError)
    case framing(BlazeFramingError)
    
    public static func isLifecycleInterruption(_ error: any Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let engineError = error as? MessagingEngineError {
            switch engineError {
            case .lifecycleInterrupted:
                return true
            case let .storage(storageError):
                return isLifecycleStorageError(storageError)
            case let .crypto(.storageFailed(storageError)):
                return isLifecycleStorageError(storageError)
            case let .http(error):
                return isLifecycleInterruption(error)
            case let .webSocket(error):
                return isLifecycleInterruption(error)
            default:
                return false
            }
        }
        if let httpError = error as? HTTPClient.HTTPClientError {
            switch httpError {
            case .cancelled, .signingFailed(.sessionInactive):
                return true
            default:
                break
            }
        }
        if let requestError = error as? WebSocketClient.RequestError,
           requestError == .cancelled || requestError == .response(.requiresUpdate) {
            return true
        }
        if let authError = error as? AuthError {
            return authError == .sessionInactive
        }
        if let storageError = error as? StorageError {
            return isLifecycleStorageError(storageError)
        }
        if let signalError = error as? SignalProtocolError {
            if case let .storageFailed(storageError) = signalError {
                return isLifecycleStorageError(storageError)
            }
            return false
        }
        return false
    }
    
    static func isPermanentHTTPRejection(_ error: any Error) -> Bool {
        guard case let HTTPClient.HTTPClientError.response(response) = error else {
            return false
        }
        return [.forbidden, .notFound, .invalidRequestBody, .invalidRequestData].contains(response)
    }
    
    /// Retrying can't fix the local identity, another user's invalid key, or make the server return another
    /// key for this account. Android cancels the job too.
    static func isPermanentSignalFailure(_ error: any Error) -> Bool {
        if error is ConsumeSignalKeyResponse.BundleConversionError {
            return true
        }
        return switch error as? SignalProtocolError {
        case .untrustedIdentity, .missingLocalIdentity:
            true
        default:
            false
        }
    }
    
    /// False for errors that fail every message, like an interruption or a full disk.
    static func isSpecificToMessage(_ error: any Error) -> Bool {
        if isLifecycleInterruption(error) {
            return false
        }
        let storageError = switch error as? SignalProtocolError {
        case let .storageFailed(underlying):
            underlying
        default:
            error as? StorageError
        }
        return switch storageError {
        case nil, .queryFailed:
            true
        default:
            false
        }
    }
    
    public static func map(_ error: any Error) -> MessagingEngineError {
        if isLifecycleInterruption(error) {
            return .lifecycleInterrupted
        }
        if let engineError = error as? MessagingEngineError {
            return engineError
        }
        if let storageError = error as? StorageError {
            return .storage(storageError)
        }
        if let httpError = error as? HTTPClient.HTTPClientError {
            return .http(httpError)
        }
        if let transferError = error as? AttachmentTransferError {
            return .attachmentTransfer(transferError)
        }
        if let requestError = error as? WebSocketClient.RequestError {
            return .webSocket(requestError)
        }
        if let signalError = error as? SignalProtocolError {
            return .crypto(signalError)
        }
        if let framingError = error as? BlazeFramingError {
            return .framing(framingError)
        }
        return .transportUnavailable
    }
    
    private static func isLifecycleStorageError(_ error: StorageError) -> Bool {
        switch error {
        case .sessionClosed, .databaseSuspended:
            true
        default:
            false
        }
    }
    
}
