import Foundation
import MixinFoundation
import MixinFoundation
import MixinStorage
import MixinTransport

struct MessageRecallIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [.messageRecall]
    
    private let userStore: UserStore
    private let userDefaults: AccountUserDefaults
    private let conversationSynchronizer: ConversationSynchronizer
    private let jobScheduler: JobScheduler
    private let attachmentPipeline: AttachmentTransferPipeline?
    private let logger: MixinLogger
    
    init(
        userStore: UserStore,
        userDefaults: AccountUserDefaults,
        conversationSynchronizer: ConversationSynchronizer,
        jobScheduler: JobScheduler,
        attachmentPipeline: AttachmentTransferPipeline?,
        logger: MixinLogger,
    ) {
        self.userStore = userStore
        self.userDefaults = userDefaults
        self.conversationSynchronizer = conversationSynchronizer
        self.jobScheduler = jobScheduler
        self.attachmentPipeline = attachmentPipeline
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
              let recallData = try? JSONDecoder.default.decode(TransferRecallData.self, from: decoded),
              !recallData.messageID.isEmpty
        else {
            logger.debug(
                category: "MessageRecallIncomingHandler",
                message: "Dropping malformed MESSAGE_RECALL payload",
                metadata: ["messageID": data.messageID],
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
        
        guard let target = try await userStore.messages.fetch(id: recallData.messageID),
              target.conversationID == data.conversationID
        else {
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
        
        let actorUserID = data.senderID
        do {
            try await conversationSynchronizer.syncUsersIfNeeded(ids: [actorUserID])
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                throw error
            }
            logger.warning(
                category: "MessageRecallIncomingHandler",
                message: "Failed to sync recall actor; continuing recall",
                metadata: [
                    "actorUserID": actorUserID,
                    "error": "\(error)",
                ],
            )
        }
        
        let transcriptChildIDs: [String]
        if target.category.hasSuffix("_TRANSCRIPT") {
            transcriptChildIDs = try await userStore.transcriptMessages.fetchChildMessageIDs(
                transcriptID: target.messageID,
            )
        } else {
            transcriptChildIDs = []
        }
        
        transaction.recalledMessageID = recallData.messageID
        transaction.recalledActorUserID = actorUserID
        transaction.accountUserID = context.account.userID
        _ = try await jobScheduler.submit(transaction)
        
        if let attachmentPipeline {
            await attachmentPipeline.cancelTransfersAndRemoveFiles(
                for: target,
                transcriptChildIDs: transcriptChildIDs,
            )
        } else if userStore.lease.isActive {
            RecalledAttachment.remove(for: target, userStore: userStore, logger: logger)
        }
        try await PinBannerSupport.clearBannerIfMatching(
            referencedMessageIDs: [recallData.messageID],
            conversationID: data.conversationID,
            userStore: userStore,
            userDefaults: userDefaults,
        )
        
        return IncomingHandleOutcome(
            transaction: nil,
            events: [
                .messageRecalled(
                    messageID: recallData.messageID,
                    conversationID: data.conversationID,
                    actorUserID: actorUserID,
                ),
            ],
        )
    }
    
}
