import Foundation
import GRDB

public struct StagedMessage: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "messages_blaze"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public var messageID: String
    public var payload: Data
    public var createdAt: String
    
    public init(
        messageID: String,
        payload: Data,
        createdAt: String,
    ) {
        self.messageID = messageID
        self.payload = payload
        self.createdAt = createdAt
    }
    
    public enum CodingKeys: String, CodingKey {
        case messageID = "_id"
        case payload = "message"
        case createdAt = "created_at"
    }
    
}
