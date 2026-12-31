import Foundation
import MixinClient
import MixinReporting

enum PINVerificationFailureHandler {
    
    static func canHandle(error: any Error) -> Bool {
        switch error {
        case HTTPClient.HTTPClientError.response(.tooManyRequests),
             HTTPClient.HTTPClientError.response(.incorrectPIN),
             is TIPNode.Error:
            true
        case let apiError as APIResponseError:
            apiError == .tooManyRequests || apiError == .incorrectPIN
        default:
            false
        }
    }
    
    /// Returns the message to display. Reports errors other than API and network failures.
    static func handle(
        error: any Error,
        client: MixinClient,
    ) async -> String {
        let apiError: APIResponseError? = switch error {
        case let HTTPClient.HTTPClientError.response(apiError):
            apiError
        case let apiError as APIResponseError:
            apiError
        default:
            nil
        }
        switch apiError {
        case .tooManyRequests:
            return R.string.localizable.error_pin_check_too_many_request()
        case .incorrectPIN:
            client.userDefaults.wallet[.lastPINVerifiedDate] = nil
            if let attempts = try? await client.http.recentIncorrectPINAttempts() {
                let count = attempts.filter { attempt in
                    Date(rfc3339: attempt).map({ -$0.timeIntervalSinceNow < 86400 }) ?? true
                }.count
                return count >= 5
                    ? R.string.localizable.error_pin_check_too_many_request()
                    : R.string.localizable.transfer_error_pin_incorrect_with_times("\(5 - count)")
            }
        case .some:
            break
        case .none:
            switch error {
            case HTTPClient.HTTPClientError.transportFailed,
                 HTTPClient.HTTPClientError.invalidResponse,
                 HTTPClient.HTTPClientError.unacceptableStatusCode:
                return error.localizedDescription
            default:
                break
            }
            if !MixinClientError.isLifecycleInterruption(error) {
                ErrorReporting.report(error: error)
            }
        }
        return error.localizedDescription
    }
    
}
