import Foundation
import CryptoKit
import MixinFoundation

struct DeviceTransferKey {
    
    enum KeyError: Error {
        case invalidLength(Int)
    }
    
    static let rawDataCount = 64
    
    let raw: Data
    
    var aes: Data {
        raw[..<firstHMACIndex]
    }
    
    var hmac: Data {
        raw[firstHMACIndex...]
    }
    
    private let firstHMACIndex: Data.Index
    
    init(raw: Data) throws(KeyError) {
        guard raw.count == Self.rawDataCount else {
            throw .invalidLength(raw.count)
        }
        self.raw = raw
        self.firstHMACIndex = raw.startIndex.advanced(by: 32)
    }
    
    init() throws(CryptoError) {
        let seed = try SecureRandom.bytes(count: 32)
        let salt = Data(repeating: 0, count: 32)
        let info = Data("Mixin Device Transfer".utf8)
        let derivedKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: seed),
            salt: salt,
            info: info,
            outputByteCount: Self.rawDataCount,
        )
        let raw = derivedKey.withUnsafeBytes { Data($0) }
        self.raw = raw
        self.firstHMACIndex = raw.startIndex.advanced(by: 32)
    }
    
}
