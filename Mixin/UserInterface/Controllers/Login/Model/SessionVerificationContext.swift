import Foundation
import MixinFoundation
import CryptoKit

final class SessionVerificationContext: Sendable {
    
    private enum InitError: Error {
        case generateRandomData
        case generateMessageData
    }
    
    let mnemonics: MixinMnemonics
    let masterKey: Ed25519PrivateKey
    let publicKey: Data
    let message: Data
    let signature: Data
    
    @concurrent
    static func generate(mnemonics: MixinMnemonics) async throws -> SessionVerificationContext {
        try SessionVerificationContext(mnemonics: mnemonics)
    }
    
    private init(mnemonics: MixinMnemonics) throws {
        let masterKey = try MasterKey.key(from: mnemonics)
        
        var messageData: Data!
        repeat {
            try Task.checkCancellation()
            guard let thisRandom = try? SecureRandom.bytes(count: 32) else {
                throw InitError.generateRandomData
            }
            let message = {
                let createdAt = DateFormatter.iso8601Full.string(from: Date())
                let random = thisRandom.hexEncodedString()
                let publicKey = masterKey.publicKey.rawRepresentation.hexEncodedString()
                return #"{"created_at":"\#(createdAt)","random":"\#(random)","master_public_hex":"\#(publicKey)"}"#
            }()
            guard let data = message.data(using: .utf8) else {
                throw InitError.generateMessageData
            }
            let hash = SHA256.hash(data: data)
            var it = hash.makeIterator()
            if it.next() == 0x00, let secondByte = it.next(), secondByte <= 0x0f {
                messageData = data
            }
        } while messageData == nil
        
        let signature = try masterKey.signature(for: messageData)
        let publicKey = masterKey.publicKey.rawRepresentation
        
        self.mnemonics = mnemonics
        self.masterKey = masterKey
        self.publicKey = publicKey
        self.message = messageData
        self.signature = signature
    }
    
}
