import Foundation
import MixinFoundation
import MixinTransport

struct PlainOutgoingEncoder: OutgoingMessageEncoder {
    
    let supportedCategories: [MessageCategory] = MessageCategory.supportedPlainContentCategories + [.appCard]
    
    func encode(context: OutgoingEncodeContext) async throws -> OutgoingEncodeOutcome {
        let category = MessageCategory(rawValue: context.message.category)
        let encoded: String
        if category?.usesBase64ContentPayload == true {
            encoded = Data(base64URLEncoded: context.content)?.base64RawURLEncodedString() ?? context.content
        } else {
            encoded = Data(context.content.utf8).base64RawURLEncodedString()
        }
        let expireIn = context.expireIn
        let param = BlazeMessageParam(
            conversationID: context.message.conversationID,
            category: context.message.category,
            dataBase64: encoded,
            status: MessageStatus.sent.rawValue,
            messageID: context.message.messageID,
            quoteMessageID: context.message.quoteMessageID,
            expireIn: expireIn > 0 ? expireIn : nil,
        )
        return .encoded(param)
    }
    
}
