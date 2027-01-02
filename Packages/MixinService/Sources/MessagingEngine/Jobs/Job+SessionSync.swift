import Foundation
import MixinStorage
import MixinTransport

extension Job {
    
    static let maxSessionSyncBatchSize = 100
    
    static func makeRefreshSessionJob(
        conversationID: String,
        userID: String,
        sessionID: String?,
    ) -> Job {
        Job(
            jobID: "refresh-session:\(conversationID):\(userID)",
            priority: Job.Priority.sendMessage.rawValue,
            action: Job.Action.refreshSession.rawValue,
            category: Job.Category.webSocket.rawValue,
            conversationID: conversationID,
            userID: userID,
            sessionID: sessionID,
        )
    }
    
    static func makeSessionReadJob(
        conversationID: String,
        messageID: String,
        status: String,
    ) -> Job {
        Job(
            jobID: UUID().uuidString.lowercased(),
            priority: Job.Priority.sendAckMessage.rawValue,
            action: Job.Action.sendSessionMessage.rawValue,
            category: Job.Category.webSocket.rawValue,
            conversationID: conversationID,
            messageID: messageID,
            status: status,
        )
    }
    
    static func makeBatchSessionReadJobs(
        conversationID: String,
        accountUserID: String,
        sessionID: String,
        receipts: [UserStore.ReadMessageReceipt],
    ) throws -> [Job] {
        guard !receipts.isEmpty else {
            return []
        }
        if receipts.count == 1, let first = receipts.first {
            return [
                makeSessionReadJob(
                    conversationID: conversationID,
                    messageID: first.messageID,
                    status: MessageStatus.read.rawValue,
                ),
            ]
        }
        return try stride(from: 0, to: receipts.count, by: maxSessionSyncBatchSize).map { start in
            let end = min(start + maxSessionSyncBatchSize, receipts.count)
            let messages = receipts[start..<end].map { receipt in
                TransferMessage(
                    messageID: receipt.messageID,
                    recipientID: nil,
                    dataBase64: nil,
                    status: MessageStatus.read.rawValue,
                    sessionID: nil,
                    expireAt: receipt.expireAt,
                )
            }
            let payload = PlainJSONMessagePayload(
                action: PlainDataAction.acknowledgeMessageReceipts.rawValue,
                messages: nil,
                messageID: nil,
                ackMessages: messages,
                content: nil,
            )
            let encodedPayload = try JSONEncoder.default.encode(payload)
            let param = BlazeMessageParam(
                conversationID: conversationID,
                recipientID: accountUserID,
                category: MessageCategory.plainJSON.rawValue,
                dataBase64: encodedPayload.base64RawURLEncodedString(),
                status: MessageStatus.sending.rawValue,
                messageID: UUID().uuidString.lowercased(),
                sessionID: sessionID,
            )
            let blazeMessage = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .createMessage,
                params: param,
            )
            return Job(
                jobID: blazeMessage.id,
                priority: Job.Priority.sendAckMessage.rawValue,
                blazeMessage: try JSONEncoder.default.encode(blazeMessage),
                action: Job.Action.sendSessionMessages.rawValue,
                category: Job.Category.webSocket.rawValue,
                conversationID: conversationID,
            )
        }
    }
    
}
