import Foundation
import MixinFoundation
import MixinFoundation
import MixinStorage
import MixinTransport

struct AppMessageIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [.appCard, .appButtonGroup]
    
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
        guard let decoded = Data(base64URLEncoded: data.dataBase64) else {
            return makeUnknownOutcome(context: context)
        }
        
        switch data.category {
        case MessageCategory.appCard.rawValue:
            guard let appCard = try? JSONDecoder.default.decode(AppCardPayload.self, from: decoded) else {
                logger.debug(
                    category: "AppMessageIncomingHandler",
                    message: "Preserving malformed APP_CARD as UNKNOWN",
                    metadata: ["messageID": data.messageID],
                )
                return makeUnknownOutcome(context: context)
            }
            if let appID = appCard.appID {
                guard !appID.isEmpty, UUID(uuidString: appID) != nil else {
                    logger.debug(
                        category: "AppMessageIncomingHandler",
                        message: "Preserving APP_CARD with invalid app_id as UNKNOWN",
                        metadata: [
                            "messageID": data.messageID,
                            "appID": appID,
                        ],
                    )
                    return makeUnknownOutcome(context: context)
                }
                try await conversationSynchronizer.syncAppIfNeeded(
                    appID: appID,
                    cardUpdatedAt: appCard.updatedAt,
                )
            }
            
        case MessageCategory.appButtonGroup.rawValue:
            guard (try? JSONDecoder.default.decode([AppButtonPayload].self, from: decoded)) != nil else {
                logger.debug(
                    category: "AppMessageIncomingHandler",
                    message: "Preserving malformed APP_BUTTON_GROUP as UNKNOWN",
                    metadata: ["messageID": data.messageID],
                )
                return makeUnknownOutcome(context: context)
            }
            
        default:
            return makeUnknownOutcome(context: context)
        }
        
        let message = Message(
            messageID: data.messageID,
            conversationID: data.conversationID,
            userID: data.senderID,
            category: data.category,
            content: decoded.base64EncodedString(),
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
            status: context.initialMessageStatus.rawValue,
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
        return IncomingContentMessageBuilder.makeOutcome(
            context: context,
            result: .message(message, transcriptMessages: [], mentions: nil, postCommitSyncs: []),
        )
    }
    
    private func makeUnknownOutcome(context: IncomingMessageContext) -> IncomingHandleOutcome {
        let unknown = IncomingContentMessageBuilder.makeUnknownMessage(
            context: context,
            targetMessageID: context.blazeData.messageID,
            senderID: context.blazeData.senderID,
        )
        return IncomingContentMessageBuilder.makeOutcome(
            context: context,
            result: .message(unknown, transcriptMessages: [], mentions: nil, postCommitSyncs: []),
        )
    }
    
}
