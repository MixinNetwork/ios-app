import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

extension Job {
    
    static func makeWebRTCCallJob(
        request: WebRTCSignalRequest,
    ) throws -> Job {
        let param = request.makeBlazeMessageParam(conversationChecksum: nil)
        let envelope = BlazeMessage(
            id: UUID().uuidString.lowercased(),
            action: .createCall,
            params: param,
        )
        return Job(
            jobID: envelope.id,
            priority: Job.Priority.sendMessage.rawValue,
            blazeMessage: try JSONEncoder.default.encode(envelope),
            action: Job.Action.sendMessage.rawValue,
            category: Job.Category.webSocket.rawValue,
            conversationID: request.conversationID,
            userID: request.recipientID,
            messageID: request.messageID,
        )
    }
    
    static func makePendingWebRTCJob(
        data: BlazeMessageData,
    ) throws -> Job {
        Job(
            jobID: UUID().uuidString.lowercased(),
            priority: Job.Priority.sendMessage.rawValue,
            blazeMessageData: try JSONEncoder.default.encode(data),
            action: Job.Action.pendingWebRTC.rawValue,
            category: Job.Category.task.rawValue,
            conversationID: data.conversationID,
            userID: data.userID,
            messageID: data.messageID,
        )
    }
    
}
