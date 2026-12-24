import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

extension Job {
    
    static let maxAckBatchSize = 100
    
    static func makeAckJob(
        messageID: String,
        status: MessageStatus,
    ) -> Job {
        let action: Job.Action
        let priority: Job.Priority
        if status == .delivered {
            action = .sendDeliveredAckMessage
            priority = .sendDeliveredAckMessage
        } else {
            action = .sendAckMessage
            priority = .sendAckMessage
        }
        let param = BlazeMessageParam(
            status: status.rawValue,
            messageID: messageID,
        )
        let blazeMessage = BlazeMessage(
            id: UUID().uuidString.lowercased(),
            action: .acknowledgeMessageReceipt,
            params: param,
        )
        let encoded = try? JSONEncoder.default.encode(blazeMessage)
        return Job(
            jobID: UUID.uniqueObjectIDString(messageID, status.rawValue, action.rawValue),
            priority: priority.rawValue,
            blazeMessage: encoded,
            action: action.rawValue,
            category: Job.Category.http.rawValue,
            messageID: messageID,
            status: status.rawValue,
        )
    }
    
    static func makeBatchReadAckJobs(receipts: [UserStore.ReadMessageReceipt]) throws -> [Job] {
        try stride(from: 0, to: receipts.count, by: maxAckBatchSize).map { start in
            let end = min(start + maxAckBatchSize, receipts.count)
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
            let encoded = try encodeBatchAckBlazeMessage(messages: messages)
            return Job(
                jobID: UUID().uuidString.lowercased(),
                priority: Job.Priority.sendAckMessage.rawValue,
                blazeMessage: encoded,
                action: Job.Action.sendAckMessages.rawValue,
                category: Job.Category.http.rawValue,
                status: MessageStatus.read.rawValue,
            )
        }
    }
    
    static func encodeBatchAckBlazeMessage(messages: [TransferMessage]) throws -> Data {
        let param = BlazeMessageParam(messages: messages)
        let blazeMessage = BlazeMessage(
            id: UUID().uuidString.lowercased(),
            action: .acknowledgeMessageReceipts,
            params: param,
        )
        return try JSONEncoder.default.encode(blazeMessage)
    }
    
    func acknowledgements() -> [TransferMessage] {
        // Current single ACK jobs store these fields directly. Older jobs may only have
        // the Blaze payload, and batch ACK jobs always store their receipts in that payload.
        lazy var params = self.blazeMessage
            .flatMap { try? JSONDecoder.default.decode(BlazeMessage.self, from: $0) }
            .flatMap(\.params)
        if self.action == Job.Action.sendAckMessages.rawValue, let messages = params?.messages {
            return messages.filter { !$0.messageID.isEmpty && $0.status?.isEmpty == false }
        }
        let messageID: String
        let status: String
        if let id = self.messageID, !id.isEmpty, let value = self.status, !value.isEmpty {
            messageID = id
            status = value
        } else if let id = params?.messageID, !id.isEmpty, let value = params?.status, !value.isEmpty {
            messageID = id
            status = value
        } else {
            return []
        }
        return [TransferMessage(
            messageID: messageID,
            recipientID: nil,
            dataBase64: nil,
            status: status,
            sessionID: nil,
            expireAt: nil,
        )]
    }
    
}
