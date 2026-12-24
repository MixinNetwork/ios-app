import Foundation
import MixinStorage
import libsignal_protocol_c

public enum SignalProtocolError: Error, Sendable, Equatable {
    
    static let missingLocalIdentityCode: Int32 = SG_ERR_MINIMUM - 1
    
    case noMemory
    case invalidArgument
    case unknown(Int32)
    case duplicateMessage
    case invalidKey
    case invalidKeyID
    case invalidMAC
    case invalidMessage
    case invalidVersion
    case legacyMessage
    case noSession
    case staleKeyExchange
    case untrustedIdentity
    case vrfVerificationFailed
    case invalidProtoBuf
    case fingerprintVersionMismatch
    case fingerprintIdentityMismatch
    case missingLocalIdentity
    case invalidPayload
    case storageFailed(StorageError)
    
    init(code: Int32) {
        switch code {
        case SG_ERR_NOMEM:
            self = .noMemory
        case SG_ERR_INVAL:
            self = .invalidArgument
        case SG_ERR_DUPLICATE_MESSAGE:
            self = .duplicateMessage
        case SG_ERR_INVALID_KEY:
            self = .invalidKey
        case SG_ERR_INVALID_KEY_ID:
            self = .invalidKeyID
        case SG_ERR_INVALID_MAC:
            self = .invalidMAC
        case SG_ERR_INVALID_MESSAGE:
            self = .invalidMessage
        case SG_ERR_INVALID_VERSION:
            self = .invalidVersion
        case SG_ERR_LEGACY_MESSAGE:
            self = .legacyMessage
        case SG_ERR_NO_SESSION:
            self = .noSession
        case SG_ERR_STALE_KEY_EXCHANGE:
            self = .staleKeyExchange
        case SG_ERR_UNTRUSTED_IDENTITY:
            self = .untrustedIdentity
        case SG_ERR_VRF_SIG_VERIF_FAILED:
            self = .vrfVerificationFailed
        case SG_ERR_INVALID_PROTO_BUF:
            self = .invalidProtoBuf
        case SG_ERR_FP_VERSION_MISMATCH:
            self = .fingerprintVersionMismatch
        case SG_ERR_FP_IDENT_MISMATCH:
            self = .fingerprintIdentityMismatch
        case Self.missingLocalIdentityCode:
            self = .missingLocalIdentity
        default:
            self = .unknown(code)
        }
    }
    
}
