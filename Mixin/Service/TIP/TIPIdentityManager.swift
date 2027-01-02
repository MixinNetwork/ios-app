import Foundation
import MixinClient

enum TIPIdentityManager {
    
    enum Error: Swift.Error {
        case identitySeedHash
    }
    
    static func identityPair(
        pinData: Data,
        client: MixinClient,
        logger: MixinLogger,
    ) async throws -> (priv: Data, watcher: Data) {
        logger.info(category: "TIPIdentityManager", message: "Generating identity pair")
        let identitySeed = try await identitySeed(client: client)
        let identityPriv = try Argon2i.hash(password: pinData, salt: identitySeed)
        let watcher = try watcher(identitySeed: identitySeed)
        return (identityPriv, watcher)
    }
    
    static func watcher(client: MixinClient) async throws -> Data {
        let seed = try await identitySeed(client: client)
        return try watcher(identitySeed: seed)
    }
    
    private static func identitySeed(client: MixinClient) async throws -> Data {
        let identity = try await client.http.tipIdentity()
        return try await client.decryptWithPINToken(identity.seed)
    }
    
    private static func watcher(identitySeed: Data) throws(Error) -> Data {
        do {
            return try SHA3.sha3_256(identitySeed)
        } catch {
            throw .identitySeedHash
        }
    }
    
}
