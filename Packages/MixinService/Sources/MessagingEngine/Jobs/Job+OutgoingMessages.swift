import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

extension Job {
    
    static func makeOutgoingMessageJob(
        messageID: String,
        conversationID: String,
        category: String,
        data: String?,
        botRecipientID: String?,
        quoteMessageID: String?,
        silentNotification: Bool,
        expireIn: Int64,
    ) throws -> Job {
        let encodedDataBase64 = data.flatMap { content in
            let isSignalMessage = category.hasPrefix("SIGNAL_") && category != MessageCategory.signalKey.rawValue
            if isSignalMessage || ["_TEXT", "_POST", "_LOCATION", "_TRANSCRIPT"].contains(where: category.hasSuffix) {
                return Data(content.utf8).base64RawURLEncodedString()
            } else {
                return Data(base64URLEncoded: content)?.base64RawURLEncodedString()
            }
        }
        let normalizedQuoteID = quoteMessageID.flatMap { $0.isEmpty ? nil : $0 }
        let params = BlazeMessageParam(
            conversationID: conversationID,
            recipientID: botRecipientID,
            category: category,
            dataBase64: encodedDataBase64,
            status: MessageStatus.sent.rawValue,
            messageID: messageID,
            quoteMessageID: normalizedQuoteID,
            silentNotification: silentNotification,
            expireIn: expireIn,
        )
        let envelope = BlazeMessage(
            id: UUID().uuidString.lowercased(),
            action: .createMessage,
            params: params,
        )
        return Job(
            jobID: envelope.id,
            priority: Job.Priority.sendMessage.rawValue,
            blazeMessage: try JSONEncoder.default.encode(envelope),
            action: Job.Action.sendMessage.rawValue,
            category: Job.Category.webSocket.rawValue,
            messageID: messageID,
        )
    }
    
    static func makeUploadAttachmentJob(
        messageID: String,
        isTranscript: Bool,
    ) -> Job {
        let action: Job.Action = isTranscript ? .uploadTranscriptAttachment : .uploadAttachment
        return Job(
            jobID: UUID().uuidString.lowercased(),
            priority: Job.Priority.sendAckMessage.rawValue,
            action: action.rawValue,
            category: Job.Category.task.rawValue,
            messageID: messageID,
        )
    }
    
    static func makeRecallMessageJob(
        messageID: String,
        conversationID: String,
    ) throws -> Job {
        let payload = TransferRecallData(messageID: messageID)
        let encodedPayload = try JSONEncoder.default.encode(payload).base64RawURLEncodedString()
        let params = BlazeMessageParam(
            conversationID: conversationID,
            category: MessageCategory.messageRecall.rawValue,
            dataBase64: encodedPayload,
            status: MessageStatus.sending.rawValue,
            messageID: messageID,
        )
        let envelope = BlazeMessage(
            id: UUID().uuidString.lowercased(),
            action: .createMessage,
            params: params,
        )
        // No message ID here, or deleting that message locally removes this job before it's sent.
        return Job(
            jobID: UUID().uuidString.lowercased(),
            priority: Job.Priority.sendMessage.rawValue,
            blazeMessage: try JSONEncoder.default.encode(envelope),
            action: Job.Action.sendMessage.rawValue,
            category: Job.Category.webSocket.rawValue,
            conversationID: conversationID,
        )
    }
    
    static func makePinMessageJob(
        messageID: String,
        pinMessageIDs: [String],
        conversationID: String,
        action: TransferPinAction,
    ) throws -> Job {
        let payload = TransferPinData(
            action: action.rawValue,
            messageIDs: pinMessageIDs,
        )
        let encodedPayload = try JSONEncoder.default.encode(payload).base64RawURLEncodedString()
        let params = BlazeMessageParam(
            conversationID: conversationID,
            category: MessageCategory.messagePin.rawValue,
            dataBase64: encodedPayload,
            status: MessageStatus.sent.rawValue,
            messageID: messageID,
        )
        let envelope = BlazeMessage(
            id: UUID().uuidString.lowercased(),
            action: .createMessage,
            params: params,
        )
        // No message ID here, or deleting that message locally removes this job before it's sent.
        return Job(
            jobID: UUID().uuidString.lowercased(),
            priority: Job.Priority.sendMessage.rawValue,
            blazeMessage: try JSONEncoder.default.encode(envelope),
            action: Job.Action.sendMessage.rawValue,
            category: Job.Category.webSocket.rawValue,
            conversationID: conversationID,
        )
    }
    
    static func makeResendMessageJob(
        message: Message,
        recipientID: String,
        sessionID: String,
    ) throws -> Job {
        let param = BlazeMessageParam(
            conversationID: message.conversationID,
            recipientID: recipientID,
            category: message.category,
            status: MessageStatus.sent.rawValue,
            messageID: message.messageID,
            sessionID: sessionID,
        )
        let blazeMessage = BlazeMessage(
            id: UUID().uuidString.lowercased(),
            action: .createMessage,
            params: param,
        )
        let encodedBlaze = try JSONEncoder.default.encode(blazeMessage)
        return Job(
            jobID: blazeMessage.id,
            priority: Job.Priority.resendMessage.rawValue,
            blazeMessage: encodedBlaze,
            action: Job.Action.resendMessage.rawValue,
            category: Job.Category.webSocket.rawValue,
            conversationID: message.conversationID,
            userID: recipientID,
            resendMessageID: UUID().uuidString.lowercased(),
            messageID: message.messageID,
            sessionID: sessionID,
        )
    }
    
}
