import Foundation
import GRDB

public struct PinMessage: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "pin_messages"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let messageID: String
    public let conversationID: String
    public let createdAt: String
    
    public init(
        messageID: String,
        conversationID: String,
        createdAt: String,
    ) {
        self.messageID = messageID
        self.conversationID = conversationID
        self.createdAt = createdAt
    }
    
    public enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case conversationID = "conversation_id"
        case createdAt = "created_at"
    }
    
}
