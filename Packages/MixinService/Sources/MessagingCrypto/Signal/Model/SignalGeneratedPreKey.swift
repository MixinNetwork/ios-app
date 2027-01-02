import Foundation

public struct SignalGeneratedPreKey: Sendable, Equatable {
    
    public let id: UInt32
    public let publicKey: Data
    public let record: Data
    
    public init(id: UInt32, publicKey: Data, record: Data) {
        self.id = id
        self.publicKey = publicKey
        self.record = record
    }
    
}
