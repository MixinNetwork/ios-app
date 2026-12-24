import Foundation
import GRDB

public struct SignalIdentity: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "identities"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let address: String
    public let registrationID: Int?
    public let publicKey: Data
    public let privateKey: Data?
    public let nextPreKeyID: Int64?
    public let timestamp: TimeInterval
    
    public init(
        address: String,
        registrationID: Int?,
        publicKey: Data,
        privateKey: Data?,
        nextPreKeyID: Int64?,
        timestamp: TimeInterval,
    ) {
        self.address = address
        self.registrationID = registrationID
        self.publicKey = publicKey
        self.privateKey = privateKey
        self.nextPreKeyID = nextPreKeyID
        self.timestamp = timestamp
    }
    
    public enum CodingKeys: String, CodingKey {
        case address
        case registrationID = "registrationId"
        case publicKey
        case privateKey
        case nextPreKeyID = "nextPreKeyId"
        case timestamp
    }
    
}
