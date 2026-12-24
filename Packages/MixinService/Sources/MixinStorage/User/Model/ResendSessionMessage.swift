import Foundation
import GRDB

public struct ResendSessionMessage: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "resend_session_messages"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let messageID: String
    public let userID: String
    public let sessionID: String
    public var status: Int
    
    public init(
        messageID: String,
        userID: String,
        sessionID: String,
        status: Int,
    ) {
        self.messageID = messageID
        self.userID = userID
        self.sessionID = sessionID
        self.status = status
    }
    
    public enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case userID = "user_id"
        case sessionID = "session_id"
        case status
    }
    
}
