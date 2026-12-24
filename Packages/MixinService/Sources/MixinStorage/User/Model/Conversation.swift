import Foundation
import GRDB

public struct Conversation: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "conversations"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let conversationID: String
    public var ownerID: String?
    public var category: String?
    public var name: String?
    public var iconURL: String?
    public var announcement: String?
    public var lastMessageID: String?
    public var lastMessageCreatedAt: String?
    public var lastReadMessageID: String?
    public var unseenMessageCount: Int?
    public var status: Int
    public var draft: String?
    public var muteUntil: String?
    public var codeURL: String?
    public var pinTime: String?
    public var expireIn: Int64?
    public var createdAt: String
    
    public init(
        conversationID: String,
        ownerID: String?,
        category: String?,
        name: String?,
        iconURL: String?,
        announcement: String?,
        lastMessageID: String?,
        lastMessageCreatedAt: String?,
        lastReadMessageID: String?,
        unseenMessageCount: Int?,
        status: Int,
        draft: String?,
        muteUntil: String?,
        codeURL: String?,
        pinTime: String?,
        expireIn: Int64?,
        createdAt: String,
    ) {
        self.conversationID = conversationID
        self.ownerID = ownerID
        self.category = category
        self.name = name
        self.iconURL = iconURL
        self.announcement = announcement
        self.lastMessageID = lastMessageID
        self.lastMessageCreatedAt = lastMessageCreatedAt
        self.lastReadMessageID = lastReadMessageID
        self.unseenMessageCount = unseenMessageCount
        self.status = status
        self.draft = draft
        self.muteUntil = muteUntil
        self.codeURL = codeURL
        self.pinTime = pinTime
        self.expireIn = expireIn
        self.createdAt = createdAt
    }
    
    public enum CodingKeys: String, CodingKey {
        case conversationID = "conversation_id"
        case ownerID = "owner_id"
        case category
        case name
        case iconURL = "icon_url"
        case announcement
        case lastMessageID = "last_message_id"
        case lastMessageCreatedAt = "last_message_created_at"
        case lastReadMessageID = "last_read_message_id"
        case unseenMessageCount = "unseen_message_count"
        case status
        case draft
        case muteUntil = "mute_until"
        case codeURL = "code_url"
        case pinTime = "pin_time"
        case expireIn = "expire_in"
        case createdAt = "created_at"
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.conversationID = try container.decode(String.self, forKey: .conversationID)
        self.ownerID = try container.decodeIfPresent(String.self, forKey: .ownerID)
        self.category = try container.decodeIfPresent(String.self, forKey: .category)
        self.name = try container.decodeIfPresent(String.self, forKey: .name)
        self.iconURL = try container.decodeIfPresent(String.self, forKey: .iconURL)
        self.announcement = try container.decodeIfPresent(String.self, forKey: .announcement)
        self.lastMessageID = try container.decodeIfPresent(String.self, forKey: .lastMessageID)
        self.lastMessageCreatedAt = try container.decodeIfPresent(String.self, forKey: .lastMessageCreatedAt)
        self.lastReadMessageID = try container.decodeIfPresent(String.self, forKey: .lastReadMessageID)
        self.unseenMessageCount = try container.decodeIfPresent(Int.self, forKey: .unseenMessageCount)
        self.status = try container.decode(Int.self, forKey: .status)
        self.draft = try container.decodeIfPresent(String.self, forKey: .draft)
        self.muteUntil = try container.decodeIfPresent(String.self, forKey: .muteUntil)
        self.codeURL = try container.decodeIfPresent(String.self, forKey: .codeURL)
        self.pinTime = try container.decodeIfPresent(String.self, forKey: .pinTime)
        self.expireIn = try container.decodeIfPresent(Int64.self, forKey: .expireIn)
        self.createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
    }
    
}
