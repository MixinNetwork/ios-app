import Foundation
import CryptoKit
import TIP
import MixinClient

extension Ed25519PrivateKey {
    
    enum ValidationError: Error {
        case invalidSeed(NSError?)
    }
    
    static func makeValidatedKey() throws -> Ed25519PrivateKey {
        var error: NSError?
        var key = Curve25519.Signing.PrivateKey()
        var goImpl = Ed25519NewKeyFromSeed(key.rawRepresentation, &error)
        while goImpl == nil || error != nil {
            key = Curve25519.Signing.PrivateKey()
            goImpl = Ed25519NewKeyFromSeed(key.rawRepresentation, &error)
        }
        return try Ed25519PrivateKey(rawRepresentation: key.rawRepresentation)
    }
    
    init(validatedRawRepresentation: Data) throws {
        var error: NSError?
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: validatedRawRepresentation)
        let goImpl = Ed25519NewKeyFromSeed(key.rawRepresentation, &error)
        guard goImpl != nil && error == nil else {
            throw ValidationError.invalidSeed(error)
        }
        try self.init(rawRepresentation: key.rawRepresentation)
    }
    
}
