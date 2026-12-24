import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

extension Job {
    
    static func makeRequestResendMessagesTriggerJob(
        conversationID: String,
        userID: String,
        sessionID: String?,
    ) -> Job {
        Job(
            jobID: "request-resend-messages:\(conversationID):\(userID):\(sessionID ?? "")",
            priority: Job.Priority.sendMessage.rawValue,
            action: Job.Action.requestResendMessages.rawValue,
            category: Job.Category.webSocket.rawValue,
            conversationID: conversationID,
            userID: userID,
            sessionID: sessionID,
        )
    }
    
    static func makeResendKeyJob(
        conversationID: String,
        userID: String,
        sessionID: String,
    ) -> Job {
        Job(
            jobID: "resend-key:\(conversationID):\(userID):\(sessionID)",
            priority: Job.Priority.sendMessage.rawValue,
            action: Job.Action.resendKey.rawValue,
            category: Job.Category.webSocket.rawValue,
            conversationID: conversationID,
            userID: userID,
            sessionID: sessionID,
        )
    }
    
    static func makePlainJSONControlJob(
        jobID: String,
        action: Job.Action,
        conversationID: String,
        recipientID: String,
        sessionID: String?,
        payload: PlainJSONMessagePayload,
    ) throws -> Job {
        let encodedPayload = try JSONEncoder.default.encode(payload)
        let messageID = UUID().uuidString.lowercased()
        let param = BlazeMessageParam(
            conversationID: conversationID,
            recipientID: recipientID,
            category: MessageCategory.plainJSON.rawValue,
            dataBase64: encodedPayload.base64RawURLEncodedString(),
            status: MessageStatus.sending.rawValue,
            messageID: messageID,
            sessionID: sessionID,
        )
        let blazeMessage = BlazeMessage(
            id: UUID().uuidString.lowercased(),
            action: .createMessage,
            params: param,
        )
        let encodedBlaze = try JSONEncoder.default.encode(blazeMessage)
        return Job(
            jobID: jobID,
            priority: Job.Priority.sendMessage.rawValue,
            blazeMessage: encodedBlaze,
            action: action.rawValue,
            category: Job.Category.webSocket.rawValue,
            conversationID: conversationID,
            userID: recipientID,
            messageID: messageID,
            sessionID: sessionID,
        )
    }
    
}
