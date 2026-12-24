import Foundation
import GRDB

public struct MessageMention: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "message_mentions"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let messageID: String
    public let conversationID: String
    public let mentionsJSON: Data
    public var hasRead: Bool
    
    public init(
        messageID: String,
        conversationID: String,
        mentionsJSON: Data,
        hasRead: Bool,
    ) {
        self.messageID = messageID
        self.conversationID = conversationID
        self.mentionsJSON = mentionsJSON
        self.hasRead = hasRead
    }
    
    public enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case conversationID = "conversation_id"
        case mentionsJSON = "mentions"
        case hasRead = "has_read"
    }
    
}
