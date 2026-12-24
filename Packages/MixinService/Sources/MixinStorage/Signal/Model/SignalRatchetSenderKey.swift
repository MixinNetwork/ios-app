import Foundation
import GRDB

public struct SignalRatchetSenderKey: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "ratchet_sender_keys"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let groupID: String
    public let senderID: String
    public let status: String
    
    public init(
        groupID: String,
        senderID: String,
        status: String,
    ) {
        self.groupID = groupID
        self.senderID = senderID
        self.status = status
    }
    
    public enum CodingKeys: String, CodingKey {
        case groupID = "groupId"
        case senderID = "senderId"
        case status
    }
    
}
