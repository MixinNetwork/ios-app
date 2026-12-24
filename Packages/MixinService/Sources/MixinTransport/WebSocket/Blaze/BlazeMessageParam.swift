import Foundation

public struct BlazeMessageParam: Sendable, Equatable, Codable {
    
    public var conversationID: String?
    public var recipientID: String?
    public var category: String?
    public var dataBase64: String?
    public var offset: String?
    public var status: String?
    public var messageID: String?
    public var quoteMessageID: String?
    public var keys: SignalKeyUploadRequest?
    public var recipients: [BlazeMessageParamSession]?
    public var messages: [TransferMessage]?
    public var sessionID: String?
    public var representativeID: String?
    public var conversationChecksum: String?
    public var mentions: [String]?
    public var trackID: String?
    public var jsep: String?
    public var recipientIDs: [String]?
    public var candidate: String?
    public var silentNotification: Bool?
    public var expireIn: Int64?
    
    public init(
        conversationID: String? = nil,
        recipientID: String? = nil,
        category: String? = nil,
        dataBase64: String? = nil,
        offset: String? = nil,
        status: String? = nil,
        messageID: String? = nil,
        quoteMessageID: String? = nil,
        keys: SignalKeyUploadRequest? = nil,
        recipients: [BlazeMessageParamSession]? = nil,
        messages: [TransferMessage]? = nil,
        sessionID: String? = nil,
        representativeID: String? = nil,
        conversationChecksum: String? = nil,
        mentions: [String]? = nil,
        trackID: String? = nil,
        jsep: String? = nil,
        recipientIDs: [String]? = nil,
        candidate: String? = nil,
        silentNotification: Bool? = nil,
        expireIn: Int64? = nil,
    ) {
        self.conversationID = conversationID
        self.recipientID = recipientID
        self.category = category
        self.dataBase64 = dataBase64
        self.offset = offset
        self.status = status
        self.messageID = messageID
        self.quoteMessageID = quoteMessageID
        self.keys = keys
        self.recipients = recipients
        self.messages = messages
        self.sessionID = sessionID
        self.representativeID = representativeID
        self.conversationChecksum = conversationChecksum
        self.mentions = mentions
        self.trackID = trackID
        self.jsep = jsep
        self.recipientIDs = recipientIDs
        self.candidate = candidate
        self.silentNotification = silentNotification
        self.expireIn = expireIn
    }
    
    private enum CodingKeys: String, CodingKey {
        case conversationID = "conversation_id"
        case recipientID = "recipient_id"
        case category
        case dataBase64 = "data_base64"
        case offset
        case status
        case messageID = "message_id"
        case quoteMessageID = "quote_message_id"
        case keys
        case recipients
        case messages
        case sessionID = "session_id"
        case representativeID = "representative_id"
        case conversationChecksum = "conversation_checksum"
        case mentions
        case trackID = "track_id"
        case jsep
        case recipientIDs = "recipient_ids"
        case candidate
        case silentNotification = "silent"
        case expireIn = "expire_in"
    }
    
}
