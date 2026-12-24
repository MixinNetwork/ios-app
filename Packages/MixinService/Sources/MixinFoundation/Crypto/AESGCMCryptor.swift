import Foundation
import CryptoKit

public enum AESGCMCryptor {
    
    public static let nonceSize = 12
    public static let validKeySizes = [16, 24, 32]
    
    public static func encrypt(
        _ plaintext: Data,
        key: Data,
    ) throws(CryptoError) -> Data {
        let nonce = try SecureRandom.bytes(count: nonceSize)
        return try encrypt(
            plaintext,
            key: key,
            nonce: nonce,
            authenticating: Data(),
        )
    }
    
    public static func encrypt(
        _ plaintext: Data,
        key: Data,
        nonce: Data,
        authenticating additionalData: Data,
    ) throws(CryptoError) -> Data {
        guard validKeySizes.contains(key.count) else {
            throw .invalidKeyLength(expected: validKeySizes, actual: key.count)
        }
        guard nonce.count == nonceSize else {
            throw .invalidNonceLength(expected: nonceSize, actual: nonce.count)
        }
        do {
            let symmetricKey = SymmetricKey(data: key)
            let gcmNonce = try AES.GCM.Nonce(data: nonce)
            let sealedBox: AES.GCM.SealedBox
            if additionalData.isEmpty {
                sealedBox = try AES.GCM.seal(
                    plaintext,
                    using: symmetricKey,
                    nonce: gcmNonce,
                )
            } else {
                sealedBox = try AES.GCM.seal(
                    plaintext,
                    using: symmetricKey,
                    nonce: gcmNonce,
                    authenticating: additionalData,
                )
            }
            guard let combined = sealedBox.combined else {
                throw CryptoError.invalidInput
            }
            return combined
        } catch let error as CryptoError {
            throw error
        } catch {
            throw .invalidInput
        }
    }
    
    public static func decrypt(
        combined: Data,
        key: Data,
    ) throws(CryptoError) -> Data {
        try decrypt(
            combined: combined,
            key: key,
            authenticating: Data(),
        )
    }
    
    public static func decrypt(
        combined: Data,
        key: Data,
        authenticating additionalData: Data,
    ) throws(CryptoError) -> Data {
        guard validKeySizes.contains(key.count) else {
            throw .invalidKeyLength(expected: validKeySizes, actual: key.count)
        }
        do {
            let symmetricKey = SymmetricKey(data: key)
            let sealedBox = try AES.GCM.SealedBox(combined: combined)
            if additionalData.isEmpty {
                return try AES.GCM.open(sealedBox, using: symmetricKey)
            } else {
                return try AES.GCM.open(
                    sealedBox,
                    using: symmetricKey,
                    authenticating: additionalData,
                )
            }
        } catch {
            throw .authenticationFailed
        }
    }
    
}
