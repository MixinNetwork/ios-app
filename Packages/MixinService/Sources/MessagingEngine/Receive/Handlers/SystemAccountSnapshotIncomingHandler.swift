import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

/// Handles transfers on the legacy network.
struct SystemAccountSnapshotIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [.systemAccountSnapshot]
    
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
        guard let decoded = Data(base64URLEncoded: data.dataBase64),
              let snapshot = try? JSONDecoder.default.decode(Snapshot.self, from: decoded)
        else {
            logger.debug(
                category: "SystemAccountSnapshotIncomingHandler",
                message: "Dropping malformed snapshot payload",
                metadata: ["messageID": data.messageID],
            )
            let transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: data.messageID,
                ackMessageID: data.messageID,
                ackStatus: .read,
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
        
        if let opponentID = snapshot.opponentId, !opponentID.isEmpty {
            _ = try await conversationSynchronizer.syncUserForParticipant(userID: opponentID)
        }
        try await conversationSynchronizer.syncLegacyAssetIfNeeded(assetID: snapshot.assetId)
        
        let message = Message(
            messageID: data.messageID,
            conversationID: data.conversationID,
            userID: data.userID,
            category: data.category,
            content: nil,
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
            status: MessageStatus.delivered.rawValue,
            action: snapshot.type,
            participantID: nil,
            snapshotID: snapshot.snapshotId,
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
            message: message,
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
            systemMutations: [.saveSnapshot(snapshot)],
            resendRecords: [],
            jobs: [Job.makeAckJob(messageID: data.messageID, status: .read)],
        )
        var events: [MessagingEvent] = [
            .messageInserted(
                messageID: data.messageID,
                conversationID: data.conversationID,
                origin: context.eventOrigin,
            ),
        ]
        if !snapshot.assetId.isEmpty {
            events.append(.legacySnapshotReceived(assetID: snapshot.assetId))
        }
        return IncomingHandleOutcome(
            transaction: transaction,
            events: events,
        )
    }
    
}
