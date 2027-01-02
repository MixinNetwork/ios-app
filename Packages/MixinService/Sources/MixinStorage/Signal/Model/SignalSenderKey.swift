import Foundation
import GRDB

public struct SignalSenderKey: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "sender_keys"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let groupID: String
    public let senderID: String
    public let record: Data
    
    public init(
        groupID: String,
        senderID: String,
        record: Data,
    ) {
        self.groupID = groupID
        self.senderID = senderID
        self.record = record
    }
    
    public enum CodingKeys: String, CodingKey {
        case groupID = "groupId"
        case senderID = "senderId"
        case record
    }
    
}
