import Foundation
import MixinClient

enum BotAPIError: Error, Sendable, Equatable, LifecycleInterruptibleError {
    
    case invalidPath
    case missingPublicKey(appID: String)
    case invalidPublicKey(appID: String)
    case signingFailed(String)
    case encodingFailed(String)
    case transportFailed(code: Int, description: String)
    case unacceptableStatusCode(Int)
    case response(APIResponseError)
    case decodingFailed(String)
    case emptyResponse
    case client(MixinClientError)
    case cancelled
    
    var worthRetrying: Bool {
        switch self {
        case let .response(error):
            error.status >= 400
        case let .unacceptableStatusCode(status):
            status >= 400
        case let .transportFailed(code, _):
            [
                NSURLErrorNotConnectedToInternet,
                NSURLErrorTimedOut,
                NSURLErrorNetworkConnectionLost,
                NSURLErrorBadServerResponse,
            ].contains(code)
        case let .client(.http(error)):
            error.worthRetrying
        case let .client(.messaging(.http(error))):
            error.worthRetrying
        default:
            false
        }
    }
    
    var isLifecycleInterruption: Bool {
        switch self {
        case .cancelled:
            true
        case let .client(error):
            MixinClientError.isLifecycleInterruption(error)
        default:
            false
        }
    }
    
}

extension BotAPIError: LocalizedError {
    
    var errorDescription: String? {
        switch self {
        case let .response(error):
            error.localizedDescription
        case let .client(error):
            error.localizedDescription
        case let .transportFailed(code, description):
            HTTPClient.HTTPClientError.transportFailed(code: code, description: description).localizedDescription
        case let .unacceptableStatusCode(code):
            R.string.localizable.error_two_parts("\(code)", R.string.localizable.mixin_server_encounters_errors())
        case .decodingFailed, .emptyResponse:
            R.string.localizable.data_parsing_error()
        default:
            nil
        }
    }
    
}
