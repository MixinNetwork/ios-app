import Foundation
import GRDB

public struct MessageHistory: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "messages_history"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let messageID: String
    
    public init(messageID: String) {
        self.messageID = messageID
    }
    
    public enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
    }
    
}
