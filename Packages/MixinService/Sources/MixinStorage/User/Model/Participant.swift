import Foundation
import GRDB

public struct Participant: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public enum Role: String, Sendable {
        case owner = "OWNER"
        case admin = "ADMIN"
    }
    
    public static let databaseTableName = "participants"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let conversationID: String
    public let userID: String
    public var role: String
    public var status: Int
    public var createdAt: String
    
    public init(
        conversationID: String,
        userID: String,
        role: String,
        status: Int,
        createdAt: String,
    ) {
        self.conversationID = conversationID
        self.userID = userID
        self.role = role
        self.status = status
        self.createdAt = createdAt
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        conversationID = try container.decode(String.self, forKey: .conversationID)
        userID = try container.decode(String.self, forKey: .userID)
        role = try container.decodeIfPresent(String.self, forKey: .role) ?? ""
        status = try container.decodeIfPresent(Int.self, forKey: .status) ?? 0
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
    }
    
    public enum CodingKeys: String, CodingKey {
        case conversationID = "conversation_id"
        case userID = "user_id"
        case role
        case status
        case createdAt = "created_at"
    }
    
}
