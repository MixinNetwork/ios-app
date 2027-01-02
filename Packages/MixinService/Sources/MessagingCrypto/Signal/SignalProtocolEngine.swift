import Foundation
import MixinFoundation
import MixinStorage
import libsignal_protocol_c

public actor SignalProtocolEngine {
    
    enum CiphertextType: UInt8, Sendable, Equatable {
        case signal = 2
        case preKey = 3
        case senderKey = 4
        case distribution = 5
    }
    
    struct CiphertextMessage: Sendable, Equatable {
        let type: CiphertextType
        let data: Data
    }
    
    public static let defaultDeviceID: Int32 = 1
    public static let protocolVersion: UInt8 = 3
    public static let signalKeyCategory = "SIGNAL_KEY"
    
    let localAccountID: String
    let context: SignalCryptoContext
    
    public init(
        store: SignalStore,
        localAccountID: String,
        logger: MixinLogger,
    ) throws(SignalProtocolError) {
        try self.init(
            keyStore: SignalKeyStore(store: store, localAccountID: localAccountID),
            logger: logger,
        )
    }
    
    public init(keyStore: SignalKeyStore, logger: MixinLogger) throws(SignalProtocolError) {
        guard let localAccountID = keyStore.localAccountID, !localAccountID.isEmpty, localAccountID != SignalKeyStore.localIdentityAddress else {
            throw .invalidArgument
        }
        self.localAccountID = localAccountID
        self.context = try SignalCryptoContext(store: keyStore, logger: logger)
    }
    
    public static func convertSessionIDToDeviceID(_ sessionID: String?) -> Int32 {
        guard let sessionID, !sessionID.isEmpty else {
            return defaultDeviceID
        }
        let digest = UUID.uniqueObjectID(sessionID).data
        var mostSigBits: Int64 = 0
        for index in 0..<8 {
            mostSigBits = (mostSigBits << 8) | Int64(digest[index])
        }
        var leastSigBits: Int64 = 0
        for index in 8..<16 {
            leastSigBits = (leastSigBits << 8) | Int64(digest[index])
        }
        let hilo = mostSigBits ^ leastSigBits
        return Int32(truncatingIfNeeded: hilo >> 32) ^ Int32(truncatingIfNeeded: hilo)
    }
    
    public static func peekResendMessageID(from encodedData: String) -> String? {
        try? SignalMessageEnvelope(encoded: encodedData).resendMessageID
    }
    
    package nonisolated func withStoreTransaction<T>(_ operation: () throws -> T) throws(SignalProtocolError) -> T {
        do {
            return try context.store.store.withTransactionSync(operation)
        } catch let error as SignalProtocolError {
            throw error
        } catch let error as StorageError {
            throw .storageFailed(error)
        } catch {
            throw .unknown(SG_ERR_UNKNOWN)
        }
    }
    
}
