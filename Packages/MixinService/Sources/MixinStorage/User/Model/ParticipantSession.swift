import Foundation
import GRDB

public struct ParticipantSession: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "participant_session"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let conversationID: String
    public let userID: String
    public let sessionID: String
    public var sentToServer: Int?
    public var createdAt: String
    public var publicKey: String?
    
    public init(
        conversationID: String,
        userID: String,
        sessionID: String,
        sentToServer: Int?,
        createdAt: String,
        publicKey: String?,
    ) {
        self.conversationID = conversationID
        self.userID = userID
        self.sessionID = sessionID
        self.sentToServer = sentToServer
        self.createdAt = createdAt
        self.publicKey = publicKey
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        conversationID = try container.decode(String.self, forKey: .conversationID)
        userID = try container.decode(String.self, forKey: .userID)
        sessionID = try container.decode(String.self, forKey: .sessionID)
        sentToServer = try container.decodeIfPresent(Int.self, forKey: .sentToServer)
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        publicKey = try container.decodeIfPresent(String.self, forKey: .publicKey)
    }
    
    public enum CodingKeys: String, CodingKey {
        case conversationID = "conversation_id"
        case userID = "user_id"
        case sessionID = "session_id"
        case sentToServer = "sent_to_server"
        case createdAt = "created_at"
        case publicKey = "public_key"
    }
    
}
