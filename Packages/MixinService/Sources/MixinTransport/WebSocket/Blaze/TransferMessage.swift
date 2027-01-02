import Foundation

public struct TransferMessage: Sendable, Equatable, Codable {
    
    public let messageID: String
    public let recipientID: String?
    public let dataBase64: String?
    public let status: String?
    public let sessionID: String?
    public let expireAt: Int64?
    
    public init(
        messageID: String,
        recipientID: String?,
        dataBase64: String?,
        status: String?,
        sessionID: String?,
        expireAt: Int64?,
    ) {
        self.messageID = messageID
        self.recipientID = recipientID
        self.dataBase64 = dataBase64
        self.status = status
        self.sessionID = sessionID
        self.expireAt = expireAt
    }
    
    private enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case recipientID = "recipient_id"
        case dataBase64 = "data_base64"
        case status
        case sessionID = "session_id"
        case expireAt = "expire_at"
    }
    
}
