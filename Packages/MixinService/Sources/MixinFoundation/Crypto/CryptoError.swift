import Foundation

public enum CryptoError: Error, Equatable, Sendable {
    case invalidKeyLength(expected: [Int], actual: Int)
    case invalidIVLength(expected: Int, actual: Int)
    case invalidNonceLength(expected: Int, actual: Int)
    case invalidInput
    case randomGenerationFailed(Int32)
    case signingFailed
    case keyAgreementFailed
    case cipherInitializationFailed(Int32)
    case cipherUpdateFailed(Int32)
    case cipherFinalizationFailed(Int32)
    case authenticationFailed
    case hashingFailed
}
