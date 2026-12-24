import Foundation

public struct SignalIdentityKeyPair: Sendable, Equatable {
    
    public let publicKey: Data
    public let privateKey: Data
    
    public init(publicKey: Data, privateKey: Data) {
        self.publicKey = publicKey
        self.privateKey = privateKey
    }
    
}
