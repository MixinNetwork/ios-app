import Foundation
import MixinClient

struct DeviceTransferPinMessage {
    
    let messageId: String
    let conversationId: String
    let createdAt: String
    
    init(pinMessage: PinMessage) {
        messageId = pinMessage.messageID
        conversationId = pinMessage.conversationID
        createdAt = pinMessage.createdAt
    }
    
    func toPinMessage() -> PinMessage {
        PinMessage(
            messageID: messageId,
            conversationID: conversationId,
            createdAt: createdAt,
        )
    }
    
}

extension DeviceTransferPinMessage: DeviceTransferRecord {
    
    enum CodingKeys: String, CodingKey {
        case messageId = "message_id"
        case conversationId = "conversation_id"
        case createdAt = "created_at"
    }
    
}
