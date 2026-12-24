import Foundation
import MixinFoundation
import MixinFoundation
import MixinStorage
import MixinTransport

struct SystemUserIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [.systemUser]
    
    private let conversationSynchronizer: ConversationSynchronizer
    private let logger: MixinLogger
    
    init(
        conversationSynchronizer: ConversationSynchronizer,
        logger: MixinLogger,
    ) {
        self.conversationSynchronizer = conversationSynchronizer
        self.logger = logger
    }
    
    func handle(context: IncomingMessageContext) async throws -> IncomingHandleOutcome {
        let data = context.blazeData
        let transaction = IncomingHandleOutcome.emptyTransaction(
            participantSessionToEnsure: context.participantSessionToEnsure,
            historyMessageID: data.messageID,
            ackMessageID: data.messageID,
            ackStatus: .read,
        )
        guard let decoded = Data(base64URLEncoded: data.dataBase64),
              let payload = try? JSONDecoder.default.decode(SystemUserMessagePayload.self, from: decoded)
        else {
            logger.debug(
                category: "SystemUserIncomingHandler",
                message: "Dropping malformed SYSTEM_USER payload",
                metadata: ["messageID": data.messageID],
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
        
        if payload.action == SystemUserMessageAction.update.rawValue, !payload.userID.isEmpty {
            await conversationSynchronizer.scheduleRefreshUsers(ids: [payload.userID])
        }
        
        return IncomingHandleOutcome(
            transaction: transaction,
            events: [],
        )
    }
    
}
