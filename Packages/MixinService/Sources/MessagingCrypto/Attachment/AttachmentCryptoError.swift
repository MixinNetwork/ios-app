import Foundation

public enum AttachmentCryptoError: Error, Sendable, Equatable {
    case invalidKeyLength(Int)
    case invalidDigestLength(Int)
    case keyGenerationFailed
    case cipherFailed(Int32)
    case hmacMismatch
    case digestMismatch
    case unexpectedEnding
    case ioFailed(String)
}
