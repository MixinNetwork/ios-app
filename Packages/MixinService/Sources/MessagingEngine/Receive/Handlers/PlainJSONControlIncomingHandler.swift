import Foundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

struct PlainJSONControlIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [.plainJSON]
    
    private let userStore: UserStore
    private let signalStore: SignalStore
    private let signalEngine: SignalProtocolEngine
    private let logger: MixinLogger
    
    init(
        userStore: UserStore,
        signalStore: SignalStore,
        signalEngine: SignalProtocolEngine,
        logger: MixinLogger,
    ) {
        self.userStore = userStore
        self.signalStore = signalStore
        self.signalEngine = signalEngine
        self.logger = logger
    }
    
    func handle(context: IncomingMessageContext) async throws -> IncomingHandleOutcome {
        let data = context.blazeData
        var transaction = IncomingHandleOutcome.emptyTransaction(
            participantSessionToEnsure: context.participantSessionToEnsure,
            historyMessageID: data.messageID,
            ackMessageID: data.messageID,
            ackStatus: .read,
        )
        guard let decoded = Data(base64URLEncoded: data.dataBase64),
              let payload = try? JSONDecoder.default.decode(PlainJSONMessagePayload.self, from: decoded)
        else {
            logger.debug(
                category: "PlainJSONControlIncomingHandler",
                message: "Dropping malformed PLAIN_JSON payload",
                metadata: ["messageID": data.messageID],
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
        
        
        var events: [MessagingEvent] = []
        switch payload.action {
        case PlainDataAction.resendKey.rawValue:
            if try await signalEngine.containsUserSession(userID: data.userID) {
                let job = Job.makeResendKeyJob(
                    conversationID: data.conversationID,
                    userID: data.userID,
                    sessionID: data.sessionID,
                )
                transaction.jobs.append(job)
            }
            
        case PlainDataAction.noKey.rawValue:
            let deviceID = SignalProtocolEngine.convertSessionIDToDeviceID(data.sessionID)
            let senderAddress = SignalAddress(name: data.userID, deviceID: deviceID).storageIdentifier
            try await signalStore.ratchetSenderKeys.delete(
                groupID: data.conversationID,
                senderID: senderAddress,
            )
            
        case PlainDataAction.resendMessages.rawValue:
            if let messageIDs = payload.messages, !messageIDs.isEmpty {
                let participant = try await userStore.participants.fetch(
                    conversationID: data.conversationID,
                    userID: data.userID,
                )
                guard participant != nil || context.needsConversationSync else {
                    break
                }
                var resendJobs: [Job] = []
                var resendRecords: [ResendSessionMessage] = []
                var seen: Set<String> = []
                for messageID in messageIDs where !messageID.isEmpty && seen.insert(messageID).inserted {
                    let existingRecord = try await userStore.resendSessionMessages.fetch(
                        messageID: messageID,
                        userID: data.userID,
                        sessionID: data.sessionID,
                    )
                    guard existingRecord == nil else {
                        continue
                    }
                    let originalMessage = try await userStore.messages.fetch(id: messageID)
                    guard let originalMessage,
                          originalMessage.conversationID == data.conversationID,
                          originalMessage.userID == context.account.userID,
                          originalMessage.category != MessageCategory.messageRecall.rawValue
                    else {
                        resendRecords.append(
                            ResendSessionMessage(
                                messageID: messageID,
                                userID: data.userID,
                                sessionID: data.sessionID,
                                status: 0,
                            ),
                        )
                        continue
                    }
                    guard originalMessage.category.hasPrefix("SIGNAL_") else {
                        continue
                    }
                    if let participant, originalMessage.createdAt <= participant.createdAt {
                        continue
                    }
                    let resendJob = try Job.makeResendMessageJob(
                        message: originalMessage,
                        recipientID: data.userID,
                        sessionID: data.sessionID,
                    )
                    resendJobs.append(resendJob)
                    resendRecords.append(
                        ResendSessionMessage(
                            messageID: messageID,
                            userID: data.userID,
                            sessionID: data.sessionID,
                            status: 1,
                        ),
                    )
                }
                transaction.resendRecords.append(contentsOf: resendRecords)
                transaction.jobs.append(contentsOf: resendJobs)
            }
            
        case PlainDataAction.acknowledgeMessageReceipts.rawValue:
            guard data.userID == context.account.userID,
                  let ackMessages = payload.ackMessages,
                  !ackMessages.isEmpty
            else {
                break
            }
            var readMessageIDs: [String] = []
            var readExpireAtByMessageID: [String: Int64] = [:]
            var mentionReadMessageIDs: [String] = []
            for item in ackMessages where !item.messageID.isEmpty {
                if item.status == MessageStatus.read.rawValue {
                    readMessageIDs.append(item.messageID)
                    if let expireAt = item.expireAt {
                        readExpireAtByMessageID[item.messageID] = expireAt
                    }
                } else if item.status == MessageMentionStatus.mentionRead.rawValue {
                    mentionReadMessageIDs.append(item.messageID)
                }
            }
            transaction.accountUserID = context.account.userID
            transaction.readMessageIDs = readMessageIDs
            transaction.readExpireAtByMessageID = readExpireAtByMessageID
            transaction.mentionReadMessageIDs = mentionReadMessageIDs
            for messageID in readMessageIDs {
                events.append(.messageStatusUpdated(messageID: messageID, status: .read))
            }
            if !mentionReadMessageIDs.isEmpty {
                events.append(.mentionsMarkedRead(messageIDs: mentionReadMessageIDs))
            }
            
        case PlainDataAction.deviceTransfer.rawValue:
            guard data.userID == context.account.userID,
                  let content = payload.content,
                  !content.isEmpty,
                  let commandData = content.data(using: .utf8)
            else {
                break
            }
            events.append(
                .deviceTransferCommandReceived(
                    data: commandData,
                    sessionID: data.sessionID,
                ),
            )
            
        default:
            logger.debug(
                category: "PlainJSONControlIncomingHandler",
                message: "Dropping unimplemented PLAIN_JSON action",
                metadata: [
                    "action": payload.action,
                    "messageID": data.messageID,
                ],
            )
        }
        
        var postCommitActions: [IncomingPostCommitAction] = []
        if !transaction.readMessageIDs.isEmpty {
            postCommitActions.append(.checkExpiredMessages)
        }
        return IncomingHandleOutcome(
            transaction: transaction,
            events: events,
            postCommitActions: postCommitActions,
        )
    }
    
}
