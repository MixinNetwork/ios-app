import Foundation
import GRDB

public struct SignalSignedPreKey: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "signed_prekeys"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let preKeyID: Int
    public let record: Data
    public let timestamp: TimeInterval
    
    public init(
        preKeyID: Int,
        record: Data,
        timestamp: TimeInterval,
    ) {
        self.preKeyID = preKeyID
        self.record = record
        self.timestamp = timestamp
    }
    
    public enum CodingKeys: String, CodingKey {
        case preKeyID = "preKeyId"
        case record
        case timestamp
    }
    
}
