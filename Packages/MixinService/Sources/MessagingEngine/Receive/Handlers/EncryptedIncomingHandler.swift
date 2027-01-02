import Foundation
import MixinFoundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

struct EncryptedIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = MessageCategory.supportedEncryptedContentCategories
    
    private let sessionPrivateKey: Ed25519PrivateKey
    private let userStore: UserStore
    private let conversationSynchronizer: ConversationSynchronizer
    private let logger: MixinLogger
    
    init(
        sessionPrivateKey: Ed25519PrivateKey,
        userStore: UserStore,
        conversationSynchronizer: ConversationSynchronizer,
        logger: MixinLogger,
    ) {
        self.sessionPrivateKey = sessionPrivateKey
        self.userStore = userStore
        self.conversationSynchronizer = conversationSynchronizer
        self.logger = logger
    }
    
    func handle(context: IncomingMessageContext) async throws -> IncomingHandleOutcome {
        let data = context.blazeData
        guard let cipher = Data(base64URLEncoded: data.dataBase64),
              let sessionID = UUID(uuidString: context.account.sessionID)
        else {
            logger.warning(
                category: "EncryptedIncomingHandler",
                message: "Cannot decrypt ENCRYPTED message due to invalid cipher or session ID",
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
        
        let decryptedData: Data
        do {
            decryptedData = try EncryptedProtocol.decrypt(
                cipher: cipher,
                with: sessionPrivateKey,
                sessionID: sessionID,
            )
        } catch {
            logger.warning(
                category: "EncryptedIncomingHandler",
                message: "Failed to decrypt ENCRYPTED message; preserving as UNKNOWN",
                metadata: [
                    "category": data.category,
                    "messageID": data.messageID,
                    "error": "\(error)",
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
            decryptedData: decryptedData,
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
