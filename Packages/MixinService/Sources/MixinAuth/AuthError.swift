import Foundation
import Security

public enum AuthError: Error, Equatable, Sendable {
    case protectedDataUnavailable
    case sessionInactive
    case keychainFailure(OSStatus)
    case invalidSessionSecret
    case accountEncodingFailed(String)
    case accountDecodingFailed(String)
    case alreadySignedIn
    case sessionMismatch
    case missingCredentials
    case invalidRequestURL
    case signingFailed
}
