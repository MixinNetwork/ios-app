import Foundation

public struct SignalGeneratedSignedPreKey: Sendable, Equatable {
    
    public let id: UInt32
    public let timestamp: UInt64
    public let publicKey: Data
    public let signature: Data
    public let record: Data
    
    public init(
        id: UInt32,
        timestamp: UInt64,
        publicKey: Data,
        signature: Data,
        record: Data,
    ) {
        self.id = id
        self.timestamp = timestamp
        self.publicKey = publicKey
        self.signature = signature
        self.record = record
    }
    
}
