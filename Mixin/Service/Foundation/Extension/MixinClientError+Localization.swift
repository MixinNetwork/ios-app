import Foundation
import MixinClient

extension HTTPClient.HTTPClientError: @retroactive LocalizedError {
    
    public var errorDescription: String? {
        switch self {
        case let .response(error):
            error.localizedDescription
        case let .transportFailed(code, description):
            switch URLError.Code(rawValue: code) {
            case .notConnectedToInternet, .cannotConnectToHost:
                R.string.localizable.no_network_connection()
            case .timedOut:
                R.string.localizable.error_connection_timeout()
            case .networkConnectionLost:
                R.string.localizable.network_connection_lost()
            default:
                description
            }
        case let .unacceptableStatusCode(code):
            switch code {
            case 429:
                R.string.localizable.error_too_many_request()
            default:
                R.string.localizable.error_two_parts("\(code)", R.string.localizable.connection_failed())
            }
        case .invalidResponse:
            "Expected HTTPURLResponse"
        case let .unexpectedFailure(error):
            error.localizedDescription
        case .decodingFailed:
            R.string.localizable.data_parsing_error()
        case .clockSkewDetected, .requestDispatchDelayed:
            R.string.localizable.error_connection_timeout()
        case .unauthorized:
            APIResponseError.unauthorized.localizedDescription
        default:
            nil
        }
    }
    
}

extension WebSocketClient.RequestError: @retroactive LocalizedError {
    
    public var errorDescription: String? {
        switch self {
        case let .response(error):
            error.localizedDescription
        case .timedOut:
            R.string.localizable.error_connection_timeout()
        default:
            nil
        }
    }
    
}

extension MessagingEngineError: @retroactive LocalizedError {
    
    public var errorDescription: String? {
        switch self {
        case let .http(error):
            error.localizedDescription
        case let .webSocket(error):
            error.localizedDescription
        default:
            nil
        }
    }
    
}

extension MixinClientError: @retroactive LocalizedError {
    
    public var errorDescription: String? {
        switch self {
        case let .http(error):
            error.localizedDescription
        case let .messaging(error):
            error.localizedDescription
        case .requiresUpdate:
            APIResponseError.requiresUpdate.localizedDescription
        default:
            nil
        }
    }
    
}
