import Foundation
import MixinClient

struct DeviceTransferMessageMention {
    
    let conversationId: String
    let messageId: String
    let hasRead: Bool
    
    init(messageMention: MessageMention) {
        conversationId = messageMention.conversationID
        messageId = messageMention.messageID
        hasRead = messageMention.hasRead
    }
    
    func toMessageMention(mentionsJSON: Data) -> MessageMention {
        MessageMention(
            messageID: messageId,
            conversationID: conversationId,
            mentionsJSON: mentionsJSON,
            hasRead: hasRead,
        )
    }
    
}

extension DeviceTransferMessageMention: DeviceTransferRecord {
    
    enum CodingKeys: String, CodingKey {
        case messageId = "message_id"
        case conversationId = "conversation_id"
        case hasRead = "has_read"
    }
    
}
