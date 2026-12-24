import CryptoKit
import Foundation
import MixinFoundation

public enum EncryptedProtocol {
    
    public struct ExtensionSession: Sendable, Equatable {
        
        public let id: UUID
        public let publicKey: Data
        
        public init(id: UUID, publicKey: Data) {
            self.id = id
            self.publicKey = publicKey
        }
        
    }
    
    private static let version: UInt8 = 0x01
    private static let versionLength = 1
    private static let sessionCountLength = 2
    private static let publicKeyLength = 32
    private static let sessionIDLength = 16
    private static let aesKeyLength = 16
    private static let keyIVLength = AESCBCCryptor.ivSize
    private static let encryptedKeyLength = 32
    private static let sessionInfoLength = sessionIDLength + keyIVLength + encryptedKeyLength
    
    public static func encrypt(
        _ message: Data,
        with privateKey: Ed25519PrivateKey,
        remotePublicKey: Data,
        remoteSessionID: UUID,
        extensionSession: ExtensionSession?,
    ) throws(EncryptedProtocolError) -> Data {
        guard let senderPublicKey = privateKey.publicKey.x25519Representation,
              senderPublicKey.count == publicKeyLength
        else {
            throw .invalidPublicKey
        }
        guard remotePublicKey.count == publicKeyLength else {
            throw .invalidPublicKey
        }
        // An extension session without a valid key can't decrypt anything. Encrypt for the bot only.
        let extensionSession = extensionSession.flatMap { session in
            session.publicKey.count == publicKeyLength ? session : nil
        }
        
        let messageKeyData: Data
        do {
            messageKeyData = try SecureRandom.bytes(count: aesKeyLength)
        } catch {
            throw .keyGenerationFailed
        }
        
        let encryptedKey = try encryptMessageKey(
            messageKeyData,
            privateKey: privateKey,
            remotePublicKey: remotePublicKey,
        )
        guard encryptedKey.count == keyIVLength + encryptedKeyLength else {
            throw .invalidEncryptedKey
        }
        
        let encryptedMessage: Data
        do {
            encryptedMessage = try AESGCMCryptor.encrypt(message, key: messageKeyData)
        } catch {
            throw .encryptionFailed
        }
        
        var output = Data()
        output.append(version)
        if let extensionSession {
            let encryptedExtensionKey = try encryptMessageKey(
                messageKeyData,
                privateKey: privateKey,
                remotePublicKey: extensionSession.publicKey,
            )
            guard encryptedExtensionKey.count == keyIVLength + encryptedKeyLength else {
                throw .invalidEncryptedKey
            }
            var count = UInt16(2).littleEndian
            withUnsafeBytes(of: &count) { output.append(contentsOf: $0) }
            output.append(senderPublicKey)
            output.append(extensionSession.id.data)
            output.append(encryptedExtensionKey)
            output.append(remoteSessionID.data)
            output.append(encryptedKey)
            output.append(encryptedMessage)
        } else {
            var count = UInt16(1).littleEndian
            withUnsafeBytes(of: &count) { output.append(contentsOf: $0) }
            output.append(senderPublicKey)
            output.append(remoteSessionID.data)
            output.append(encryptedKey)
            output.append(encryptedMessage)
        }
        return output
    }
    
    public static func decrypt(
        cipher: Data,
        with privateKey: Ed25519PrivateKey,
        sessionID: UUID,
    ) throws(EncryptedProtocolError) -> Data {
        let headerPrefixLength = versionLength + sessionCountLength
        guard !cipher.isEmpty else {
            throw .badCipher
        }
        guard cipher[cipher.startIndex] == version else {
            throw .unsupportedVersion
        }
        guard cipher.count > headerPrefixLength else {
            throw .badCipher
        }
        
        let countStart = cipher.startIndex.advanced(by: versionLength)
        let countEnd = cipher.startIndex.advanced(by: headerPrefixLength)
        var rawCount: UInt16 = 0
        _ = withUnsafeMutableBytes(of: &rawCount) { destination in
            cipher[countStart..<countEnd].withUnsafeBytes { source in
                source.copyBytes(to: destination)
            }
        }
        let sessionCount = Int(UInt16(littleEndian: rawCount))
        let sessionsStartOffset = headerPrefixLength + publicKeyLength
        let boxOffset = sessionsStartOffset + sessionCount * sessionInfoLength
        guard sessionCount > 0, cipher.count > boxOffset else {
            throw .badCipher
        }
        
        let mySessionIDData = sessionID.data
        var matchedIndex: Int?
        for index in 0..<sessionCount {
            let offset = sessionsStartOffset + index * sessionInfoLength
            let start = cipher.startIndex.advanced(by: offset)
            let end = cipher.startIndex.advanced(by: offset + sessionIDLength)
            if cipher[start..<end] == mySessionIDData {
                matchedIndex = index
                break
            }
        }
        guard let sessionIndex = matchedIndex else {
            throw .noSessionIDMatches
        }
        
        let senderKeyStart = cipher.startIndex.advanced(by: headerPrefixLength)
        let senderKeyEnd = cipher.startIndex.advanced(by: sessionsStartOffset)
        let senderPublicKey = Data(cipher[senderKeyStart..<senderKeyEnd])
        
        let sessionOffset = sessionsStartOffset + sessionIndex * sessionInfoLength
        let keyIVStart = cipher.startIndex.advanced(by: sessionOffset + sessionIDLength)
        let keyIVEnd = cipher.startIndex.advanced(by: sessionOffset + sessionIDLength + keyIVLength)
        let keyIV = Data(cipher[keyIVStart..<keyIVEnd])
        
        let encryptedKeyEnd = cipher.startIndex.advanced(by: sessionOffset + sessionInfoLength)
        let encryptedKey = Data(cipher[keyIVEnd..<encryptedKeyEnd])
        
        let sealedBoxStart = cipher.startIndex.advanced(by: boxOffset)
        let sealedBoxData = Data(cipher[sealedBoxStart...])
        
        let sharedSecret: Data
        do {
            sharedSecret = try privateKey.sharedSecret(with: senderPublicKey)
        } catch {
            throw .agreementFailed
        }
        
        let messageKeyData: Data
        do {
            messageKeyData = try AESCBCCryptor.decrypt(
                encryptedKey,
                key: sharedSecret,
                iv: keyIV,
            )
        } catch {
            throw .decryptionFailed
        }
        
        do {
            return try AESGCMCryptor.decrypt(
                combined: sealedBoxData,
                key: messageKeyData,
            )
        } catch {
            throw .decryptionFailed
        }
    }
    
    private static func encryptMessageKey(
        _ messageKey: Data,
        privateKey: Ed25519PrivateKey,
        remotePublicKey: Data,
    ) throws(EncryptedProtocolError) -> Data {
        let sharedSecret: Data
        do {
            sharedSecret = try privateKey.sharedSecret(with: remotePublicKey)
        } catch {
            throw .agreementFailed
        }
        do {
            return try AESCBCCryptor.encrypt(messageKey, key: sharedSecret)
        } catch {
            throw .encryptionFailed
        }
    }
    
}
