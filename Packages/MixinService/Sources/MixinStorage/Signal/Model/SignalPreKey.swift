import Foundation
import GRDB

public struct SignalPreKey: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "prekeys"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let preKeyID: Int
    public let record: Data
    
    public init(preKeyID: Int, record: Data) {
        self.preKeyID = preKeyID
        self.record = record
    }
    
    public enum CodingKeys: String, CodingKey {
        case preKeyID = "preKeyId"
        case record
    }
    
}
