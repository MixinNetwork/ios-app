import Foundation
import GRDB

public struct Job: Sendable, Equatable, Codable, FetchableRecord, MutablePersistableRecord {
    
    public static let databaseTableName = "jobs"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public var orderID: Int64?
    public let jobID: String
    public var priority: Int
    public var blazeMessage: Data?
    public var blazeMessageData: Data?
    public var action: String
    public var category: String
    public var conversationID: String?
    public var userID: String?
    public var resendMessageID: String?
    public var messageID: String?
    public var status: String?
    public var sessionID: String?
    
    public init(
        orderID: Int64? = nil,
        jobID: String,
        priority: Int,
        blazeMessage: Data? = nil,
        blazeMessageData: Data? = nil,
        action: String,
        category: String,
        conversationID: String? = nil,
        userID: String? = nil,
        resendMessageID: String? = nil,
        messageID: String? = nil,
        status: String? = nil,
        sessionID: String? = nil,
    ) {
        self.orderID = orderID
        self.jobID = jobID
        self.priority = priority
        self.blazeMessage = blazeMessage
        self.blazeMessageData = blazeMessageData
        self.action = action
        self.category = category
        self.conversationID = conversationID
        self.userID = userID
        self.resendMessageID = resendMessageID
        self.messageID = messageID
        self.status = status
        self.sessionID = sessionID
    }
    
    public enum CodingKeys: String, CodingKey {
        case orderID = "orderId"
        case jobID = "job_id"
        case priority
        case blazeMessage = "blaze_message"
        case blazeMessageData = "blaze_message_data"
        case action
        case category
        case conversationID = "conversation_id"
        case userID = "user_id"
        case resendMessageID = "resend_message_id"
        case messageID = "message_id"
        case status
        case sessionID = "session_id"
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.orderID = try container.decodeIfPresent(Int64.self, forKey: .orderID)
        self.jobID = try container.decode(String.self, forKey: .jobID)
        self.priority = try container.decode(Int.self, forKey: .priority)
        self.blazeMessage = try container.decodeIfPresent(Data.self, forKey: .blazeMessage)
        self.blazeMessageData = try container.decodeIfPresent(Data.self, forKey: .blazeMessageData)
        self.action = try container.decode(String.self, forKey: .action)
        // Legacy jobs can have a NULL category, which MixinServices reads as an empty string.
        self.category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
        self.conversationID = try container.decodeIfPresent(String.self, forKey: .conversationID)
        self.userID = try container.decodeIfPresent(String.self, forKey: .userID)
        self.resendMessageID = try container.decodeIfPresent(String.self, forKey: .resendMessageID)
        self.messageID = try container.decodeIfPresent(String.self, forKey: .messageID)
        self.status = try container.decodeIfPresent(String.self, forKey: .status)
        self.sessionID = try container.decodeIfPresent(String.self, forKey: .sessionID)
    }
    
    public mutating func didInsert(_ inserted: InsertionSuccess) {
        orderID = inserted.rowID
    }
    
}

extension Job {
    
    public enum Action: String, Sendable, Equatable, Codable {
        case requestResendKey = "REQUEST_RESEND_KEY"
        case requestResendMessages = "REQUEST_RESEND_MESSAGES"
        case resendMessage = "RESEND_MESSAGE"
        case resendKey = "RESEND_KEY"
        case sendNoKey = "SEND_NO_KEY"
        case sendMessage = "SEND_MESSAGE"
        case sendAckMessage = "SEND_ACK_MESSAGE"
        case sendAckMessages = "SEND_ACK_MESSAGES"
        case sendDeliveredAckMessage = "SEND_DELIVERED_ACK_MESSAGE"
        case refreshSession = "REFRESH_SESSION"
        case sendSessionMessage = "SEND_SESSION_MESSAGE"
        case sendSessionMessages = "SEND_SESSION_MESSAGES"
        case recoverAttachment = "RECOVER_ATTACHMENT"
        case uploadAttachment = "UPLOAD_ATTACHMENT"
        case uploadTranscriptAttachment = "UPLOAD_TRANSCRIPT_ATTACHMENT"
        case pendingWebRTC = "PENDING_WEBRTC"
    }
    
    public enum Category: String, Sendable, Equatable, Codable {
        case webSocket = "WebSocket"
        case http = "Http"
        case task = "Task"
    }
    
    public enum Priority: Int, Sendable, Equatable, Codable {
        case sendMessage = 18
        case resendMessage = 15
        case sendDeliveredAckMessage = 7
        case sendAckMessage = 5
    }
    
}
