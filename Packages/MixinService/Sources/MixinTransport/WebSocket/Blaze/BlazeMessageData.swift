import Foundation

public struct BlazeMessageData: Sendable, Equatable, Codable {
    
    public let conversationID: String
    public let userID: String
    public let messageID: String
    public let category: String
    public let dataBase64: String
    public let status: String
    public let createdAt: String
    public let updatedAt: String
    public let source: String
    public let quoteMessageID: String
    public let representativeID: String
    public let sessionID: String
    public let silentNotification: Bool
    public let expireIn: Int64
    
    public var senderID: String {
        representativeID.isEmpty ? userID : representativeID
    }
    
    public init(
        conversationID: String,
        userID: String,
        messageID: String,
        category: String,
        dataBase64: String,
        status: String,
        createdAt: String,
        updatedAt: String,
        source: String,
        quoteMessageID: String,
        representativeID: String,
        sessionID: String,
        silentNotification: Bool,
        expireIn: Int64,
    ) {
        self.conversationID = conversationID
        self.userID = userID
        self.messageID = messageID
        self.category = category
        self.dataBase64 = dataBase64
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.source = source
        self.quoteMessageID = quoteMessageID
        self.representativeID = representativeID
        self.sessionID = sessionID
        self.silentNotification = silentNotification
        self.expireIn = expireIn
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.conversationID = try container.decode(String.self, forKey: .conversationID)
        self.userID = try container.decode(String.self, forKey: .userID)
        self.messageID = try container.decode(String.self, forKey: .messageID)
        self.category = try container.decode(String.self, forKey: .category)
        self.dataBase64 = try container.decode(String.self, forKey: .dataBase64)
        self.status = try container.decode(String.self, forKey: .status)
        self.createdAt = try container.decode(String.self, forKey: .createdAt)
        self.updatedAt = try container.decode(String.self, forKey: .updatedAt)
        self.source = try container.decode(String.self, forKey: .source)
        self.quoteMessageID = try container.decodeIfPresent(String.self, forKey: .quoteMessageID) ?? ""
        self.representativeID = try container.decodeIfPresent(String.self, forKey: .representativeID) ?? ""
        self.sessionID = try container.decodeIfPresent(String.self, forKey: .sessionID) ?? ""
        self.silentNotification = try container.decodeIfPresent(Bool.self, forKey: .silentNotification) ?? false
        self.expireIn = try container.decodeIfPresent(Int64.self, forKey: .expireIn) ?? 0
    }
    
    private enum CodingKeys: String, CodingKey {
        case conversationID = "conversation_id"
        case userID = "user_id"
        case messageID = "message_id"
        case category
        case dataBase64 = "data_base64"
        case status
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case source
        case quoteMessageID = "quote_message_id"
        case representativeID = "representative_id"
        case sessionID = "session_id"
        case silentNotification = "silent"
        case expireIn = "expire_in"
    }
    
}
