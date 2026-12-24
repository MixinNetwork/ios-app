import Foundation
import MixinFoundation
import MixinFoundation
import MixinStorage
import MixinTransport

struct MessagePinIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [.messagePin]
    
    private let userStore: UserStore
    private let userDefaults: AccountUserDefaults
    private let jobScheduler: JobScheduler
    private let logger: MixinLogger
    
    init(
        userStore: UserStore,
        userDefaults: AccountUserDefaults,
        jobScheduler: JobScheduler,
        logger: MixinLogger,
    ) {
        self.userStore = userStore
        self.userDefaults = userDefaults
        self.jobScheduler = jobScheduler
        self.logger = logger
    }
    
    func handle(context: IncomingMessageContext) async throws -> IncomingHandleOutcome {
        let data = context.blazeData
        guard try await userStore.conversations.fetch(id: data.conversationID) != nil,
              let decoded = Data(base64URLEncoded: data.dataBase64),
              let pinData = try? JSONDecoder.default.decode(TransferPinData.self, from: decoded),
              let action = TransferPinAction(rawValue: pinData.action)
        else {
            logger.debug(
                category: "MessagePinIncomingHandler",
                message: "Preserving invalid MESSAGE_PIN as UNKNOWN",
                metadata: ["messageID": data.messageID],
            )
            let unknownMessage = Message(
                messageID: data.messageID,
                conversationID: data.conversationID,
                userID: data.senderID,
                category: data.category,
                content: Data(base64URLEncoded: data.dataBase64)?.base64EncodedString() ?? data.dataBase64,
                mediaURL: nil,
                mediaMimeType: nil,
                mediaSize: nil,
                mediaDuration: nil,
                mediaWidth: nil,
                mediaHeight: nil,
                mediaHash: nil,
                mediaKey: nil,
                mediaDigest: nil,
                mediaStatus: nil,
                mediaWaveform: nil,
                thumbImage: nil,
                thumbURL: nil,
                status: MessageStatus.unknown.rawValue,
                action: nil,
                participantID: nil,
                snapshotID: nil,
                name: nil,
                stickerID: nil,
                sharedUserID: nil,
                quoteMessageID: nil,
                quoteContent: nil,
                createdAt: data.createdAt,
                albumID: nil,
                caption: nil,
            )
            let transaction = UserStore.IncomingMessageTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                message: unknownMessage,
                isRedecrypt: false,
                transcriptMessages: [],
                mentionsJSON: nil,
                mentionsHasRead: false,
                accountUserID: context.account.userID,
                expireIn: data.expireIn,
                historyMessageID: nil,
                recalledMessageID: nil,
                recalledActorUserID: nil,
                readMessageIDs: [],
                readExpireAtByMessageID: [:],
                mentionReadMessageIDs: [],
                pinMutation: nil,
                systemMutations: [],
                resendRecords: [],
                jobs: [Job.makeAckJob(messageID: data.messageID, status: .delivered)],
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [
                    .messageInserted(
                        messageID: data.messageID,
                        conversationID: data.conversationID,
                        origin: context.eventOrigin,
                    ),
                ],
            )
        }
        
        switch action {
        case .pin:
            let notices = try await PinMessageNotices(
                messageIDs: pinData.messageIDs,
                firstNoticeID: data.messageID,
                conversationID: data.conversationID,
                userID: data.userID,
                createdAt: data.createdAt,
                includeMissing: true,
                userStore: userStore,
            )
            var transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: notices.messages.isEmpty ? data.messageID : nil,
                ackMessageID: data.messageID,
                ackStatus: .delivered,
            )
            transaction.accountUserID = context.account.userID
            transaction.message = notices.messages.first
            transaction.additionalMessages = Array(notices.messages.dropFirst())
            transaction.additionalMentions = notices.mentions
            if !notices.pinnedIDs.isEmpty {
                transaction.pinMutation = .pin(
                    conversationID: data.conversationID,
                    messageIDs: notices.pinnedIDs,
                    createdAt: data.createdAt,
                )
            }
            let saved = try await jobScheduler.submit(transaction)
            var events: [MessagingEvent] = saved ? notices.messages.map { notice in
                .messageInserted(
                    messageID: notice.messageID,
                    conversationID: data.conversationID,
                    origin: context.eventOrigin,
                )
            } : []
            if let bannerID = notices.bannerMessageID {
                PinBannerSupport.setBanner(
                    noticeMessageID: bannerID,
                    conversationID: data.conversationID,
                    userDefaults: userDefaults,
                )
                events.append(.messagesPinned(
                    conversationID: data.conversationID,
                    messageIDs: notices.pinnedIDs,
                    noticeMessageID: bannerID,
                ))
            }
            return IncomingHandleOutcome(
                transaction: nil,
                events: events,
            )
            
        case .unpin:
            let unpinIDs = pinData.messageIDs.filter { !$0.isEmpty }
            var transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: data.messageID,
                ackMessageID: data.messageID,
                ackStatus: .delivered,
            )
            if !unpinIDs.isEmpty {
                transaction.pinMutation = .unpin(
                    conversationID: data.conversationID,
                    messageIDs: unpinIDs,
                )
            }
            _ = try await jobScheduler.submit(transaction)
            try await PinBannerSupport.clearBannerIfMatching(
                referencedMessageIDs: unpinIDs,
                conversationID: data.conversationID,
                userStore: userStore,
                userDefaults: userDefaults,
            )
            return IncomingHandleOutcome(
                transaction: nil,
                events: unpinIDs.isEmpty
                    ? []
                    : [.messagesUnpinned(conversationID: data.conversationID, messageIDs: unpinIDs)],
            )
        }
    }
    
}
