import Foundation
import MixinFoundation
import MixinFoundation
import MixinStorage
import MixinTransport

struct SystemCircleIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [.systemCircle]
    
    private let userStore: UserStore
    private let conversationSynchronizer: ConversationSynchronizer
    private let logger: MixinLogger
    
    init(
        userStore: UserStore,
        conversationSynchronizer: ConversationSynchronizer,
        logger: MixinLogger,
    ) {
        self.userStore = userStore
        self.conversationSynchronizer = conversationSynchronizer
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
              let payload = try? JSONDecoder.default.decode(SystemCircleMessagePayload.self, from: decoded)
        else {
            logger.debug(
                category: "SystemCircleIncomingHandler",
                message: "Dropping malformed SYSTEM_CIRCLE payload",
                metadata: ["messageID": data.messageID],
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
        
        switch payload.action {
        case SystemCircleMessageAction.create.rawValue, SystemCircleMessageAction.update.rawValue:
            await conversationSynchronizer.scheduleRefreshCircle(circleID: payload.circleID)
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
            
        case SystemCircleMessageAction.add.rawValue:
            guard let conversationID = payload.resolvedConversationID(
                accountUserID: context.account.userID,
            ) else {
                return IncomingHandleOutcome(
                    transaction: transaction,
                    events: [],
                )
            }
            if !(try await userStore.circles.circleExists(id: payload.circleID)) {
                await conversationSynchronizer.scheduleRefreshCircle(circleID: payload.circleID)
            }
            if let userID = payload.userID, !userID.isEmpty {
                do {
                    try await conversationSynchronizer.syncUsersIfNeeded(ids: [userID])
                } catch {
                    if MessagingEngineError.isLifecycleInterruption(error) {
                        throw error
                    }
                    logger.warning(
                        category: "SystemCircleIncomingHandler",
                        message: "Failed to sync user for SYSTEM_CIRCLE ADD",
                        metadata: [
                            "circleID": payload.circleID,
                            "userID": userID,
                            "error": "\(error)",
                        ],
                    )
                }
            }
            transaction.systemMutations = [
                .saveCircleConversation(
                    circleID: payload.circleID,
                    conversationID: conversationID,
                    userID: payload.userID,
                    createdAt: data.updatedAt,
                ),
            ]
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [.circleConversationsChanged(circleID: payload.circleID)],
            )
            
        case SystemCircleMessageAction.remove.rawValue:
            guard let conversationID = payload.resolvedConversationID(
                accountUserID: context.account.userID,
            ) else {
                return IncomingHandleOutcome(
                    transaction: transaction,
                    events: [],
                )
            }
            transaction.systemMutations = [
                .removeCircleConversation(
                    circleID: payload.circleID,
                    conversationID: conversationID,
                ),
            ]
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [.circleConversationsChanged(circleID: payload.circleID)],
            )
            
        case SystemCircleMessageAction.delete.rawValue:
            transaction.systemMutations = [
                .deleteCircle(circleID: payload.circleID),
            ]
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [.circleDeleted(circleID: payload.circleID)],
            )
            
        default:
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
    }
    
}
