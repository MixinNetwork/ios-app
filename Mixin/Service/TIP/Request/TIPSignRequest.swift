import Foundation
import MixinFoundation
import TIP

struct TIPSignRequest: Encodable, Sendable {
    
    enum InitError: Error {
        case signerIdentity
        case esum
        case cryptoEncrypt(NSError?)
    }
    
    enum CodingKeys: CodingKey {
        case signature
        case identity
        case data
        case watcher
        case action
    }
    
    private struct SignData: Encodable {
        let identity: String
        let assignee: String?
        let ephemeral: String
        let watcher: String
        let nonce: UInt64
        let grace: UInt64
        let rotate: String?
    }
    
    let signature: String
    let identity: String
    let data: String
    let watcher: String
    let action = "SIGN"
    
    init(
        userSk: TIPScalar,
        signer: TIPSigner,
        ephemeral: Data,
        watcher: Data,
        nonce: UInt64,
        grace: UInt64,
        assignee: Data?,
    ) throws {
        var error: NSError?
        let userPk = try userSk.publicKey()
        guard let signerIdentity = signer.identity.data(using: .utf8) else {
            throw InitError.signerIdentity
        }
        let esum: Data
        do {
            esum = try SHA3.sha3_256(ephemeral + signerIdentity)
        } catch {
            throw InitError.esum
        }
        
        var msg = userPk + esum
        withUnsafeBytes(of: nonce.bigEndian) { msg.append(contentsOf: $0) }
        withUnsafeBytes(of: grace.bigEndian) { msg.append(contentsOf: $0) }
        if let assignee {
            msg.append(assignee)
        }
        let sig = try userSk.sign(message: msg).hexEncodedString()
        
        let userPkString = TIPPoint.publicKeyString(publicKey: userPk)
        let watcherString = watcher.hexEncodedString()
        let signData = SignData(
            identity: userPkString,
            assignee: assignee?.hexEncodedString(),
            ephemeral: esum.hexEncodedString(),
            watcher: watcherString,
            nonce: nonce,
            grace: grace,
            rotate: nil,
        )
        let signJSON = try JSONEncoder.default.encode(signData)
        let cipher = TipEncrypt(
            signer.identity,
            userSk.bytes.hexEncodedString(),
            signJSON,
            &error,
        )
        guard let cipher, error == nil else {
            throw InitError.cryptoEncrypt(error)
        }
        
        self.signature = sig
        self.identity = userPkString
        self.data = cipher.base64RawURLEncodedString()
        self.watcher = watcherString
    }
    
}
