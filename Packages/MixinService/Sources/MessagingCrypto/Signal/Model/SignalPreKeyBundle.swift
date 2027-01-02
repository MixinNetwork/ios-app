import Foundation

public struct SignalPreKeyBundle: Sendable, Equatable {
    
    public let registrationID: UInt32
    public let deviceID: Int32
    public let preKeyID: UInt32
    public let preKeyPublic: Data?
    public let signedPreKeyID: UInt32
    public let signedPreKeyPublic: Data
    public let signedPreKeySignature: Data
    public let identityKeyPublic: Data
    
    public init(
        registrationID: UInt32,
        deviceID: Int32,
        preKeyID: UInt32,
        preKeyPublic: Data?,
        signedPreKeyID: UInt32,
        signedPreKeyPublic: Data,
        signedPreKeySignature: Data,
        identityKeyPublic: Data,
    ) {
        self.registrationID = registrationID
        self.deviceID = deviceID
        self.preKeyID = preKeyID
        self.preKeyPublic = preKeyPublic
        self.signedPreKeyID = signedPreKeyID
        self.signedPreKeyPublic = signedPreKeyPublic
        self.signedPreKeySignature = signedPreKeySignature
        self.identityKeyPublic = identityKeyPublic
    }
    
}
