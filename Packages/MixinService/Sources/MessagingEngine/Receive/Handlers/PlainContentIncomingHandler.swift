import Foundation
import MixinFoundation
import MixinFoundation
import MixinStorage
import MixinTransport

struct PlainContentIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = MessageCategory.supportedPlainContentCategories
    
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
        guard let decoded = Data(base64URLEncoded: data.dataBase64) else {
            logger.debug(
                category: "PlainContentIncomingHandler",
                message: "Preserving malformed base64 PLAIN message as UNKNOWN",
                metadata: [
                    "category": data.category,
                    "messageID": data.messageID,
                ],
            )
            let unknown = IncomingContentMessageBuilder.makeUnknownMessage(
                context: context,
                targetMessageID: data.messageID,
                senderID: data.senderID,
            )
            return IncomingContentMessageBuilder.makeOutcome(
                context: context,
                result: .message(unknown, transcriptMessages: [], mentions: nil, postCommitSyncs: []),
            )
        }
        let result = try await IncomingContentMessageBuilder.buildAsync(
            context: context,
            decryptedData: decoded,
            userStore: userStore,
            conversationSynchronizer: conversationSynchronizer,
            logger: logger,
        )
        return IncomingContentMessageBuilder.makeOutcome(
            context: context,
            result: result,
        )
    }
    
}
