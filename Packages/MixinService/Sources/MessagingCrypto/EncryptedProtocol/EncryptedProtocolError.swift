import Foundation

public enum EncryptedProtocolError: Error, Sendable, Equatable {
    case unsupportedVersion
    case invalidPublicKey
    case invalidEncryptedKey
    case keyGenerationFailed
    case agreementFailed
    case badCipher
    case noSessionIDMatches
    case encryptionFailed
    case decryptionFailed
}
