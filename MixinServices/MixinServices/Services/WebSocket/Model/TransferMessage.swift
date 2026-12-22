import Foundation

struct TransferMessage: Codable {

    let messageId: String
    let recipientId: String?
    let dataBase64: String?
    let status: String?
    let sessionId: String?
    let expireAt: Int64?

    enum CodingKeys: String, CodingKey {
        case messageId = "message_id"
        case recipientId = "recipient_id"
        case dataBase64 = "data_base64"
        case status
        case sessionId = "session_id"
        case expireAt = "expire_at"
    }
}

extension TransferMessage {

    init(recipientId: String, dataBase64: String, status: String? = nil, sessionId: String? = nil, expireAt: Int64? = nil) {
        self.messageId = UUID().uuidString.lowercased()
        self.recipientId = recipientId
        self.dataBase64 = dataBase64
        self.status = status
        self.sessionId = sessionId
        self.expireAt = expireAt
    }

    init(messageId: String, status: String, expireAt: Int64? = nil) {
        self.messageId = messageId
        self.status = status
        self.recipientId = nil
        self.dataBase64 = nil
        self.sessionId = nil
        self.expireAt = expireAt
    }
}
