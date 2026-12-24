import Foundation
import MixinFoundation
import MixinFoundation
import MixinStorage
import MixinTransport

struct SystemSafeSnapshotIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [.systemSafeSnapshot, .systemSafeInscription]
    
    private let conversationSynchronizer: ConversationSynchronizer
    private let jobScheduler: JobScheduler
    private let logger: MixinLogger
    
    init(
        conversationSynchronizer: ConversationSynchronizer,
        jobScheduler: JobScheduler,
        logger: MixinLogger,
    ) {
        self.conversationSynchronizer = conversationSynchronizer
        self.jobScheduler = jobScheduler
        self.logger = logger
    }
    
    func handle(context: IncomingMessageContext) async throws -> IncomingHandleOutcome {
        let data = context.blazeData
        guard let decoded = Data(base64URLEncoded: data.dataBase64),
              let payload = try? JSONDecoder.default.decode(SafeSnapshotMessagePayload.self, from: decoded)
        else {
            logger.debug(
                category: "SystemSafeSnapshotIncomingHandler",
                message: "Dropping malformed safe snapshot payload",
                metadata: [
                    "category": data.category,
                    "messageID": data.messageID,
                ],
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
        
        let snapshot = payload.snapshot
        if !snapshot.opponentID.isEmpty {
            _ = try await conversationSynchronizer.syncUserForParticipant(userID: snapshot.opponentID)
        }
        try await conversationSynchronizer.syncSafeAssetAndChainIfNeeded(assetID: snapshot.assetID)
        
        let inscriptionHash = snapshot.inscriptionHash.flatMap { $0.isEmpty ? nil : $0 }
        let messageCategory: MessageCategory = inscriptionHash != nil
            ? .systemSafeInscription
            : .systemSafeSnapshot
        var messageContent: String?
        var needsInscriptionRefresh = false
        if let inscriptionHash {
            do {
                let item = try await conversationSynchronizer.fetchAndSaveInscription(
                    inscriptionHash: inscriptionHash,
                )
                messageContent = item.encodedMessageContent()
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    throw error
                }
                logger.warning(
                    category: "SystemSafeSnapshotIncomingHandler",
                    message: "Inscription fetch failed; scheduling background refresh",
                    metadata: [
                        "inscriptionHash": inscriptionHash,
                        "messageID": data.messageID,
                        "error": "\(error)",
                    ],
                )
                needsInscriptionRefresh = true
            }
        }
        
        let message = Message(
            messageID: data.messageID,
            conversationID: data.conversationID,
            userID: data.userID,
            category: messageCategory.rawValue,
            content: messageContent,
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
            snapshotID: snapshot.snapshotID,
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
            systemMutations: [.saveSafeSnapshot(snapshot, depositHash: payload.depositHash)],
            resendRecords: [],
            jobs: [Job.makeAckJob(messageID: data.messageID, status: .read)],
        )
        let saved = try await jobScheduler.submit(transaction)
        if needsInscriptionRefresh, let inscriptionHash {
            await conversationSynchronizer.scheduleRefreshInscription(
                inscriptionHash: inscriptionHash,
                messageID: saved ? data.messageID : nil,
                snapshotID: snapshot.snapshotID,
            )
        }
        var events: [MessagingEvent] = []
        if saved {
            events.append(
                .messageInserted(
                    messageID: data.messageID,
                    conversationID: data.conversationID,
                    origin: context.eventOrigin,
                ),
            )
        }
        events.append(
            .safeSnapshotReceived(
                snapshotID: snapshot.snapshotID,
                assetID: snapshot.assetID,
                inscriptionHash: inscriptionHash,
            ),
        )
        return IncomingHandleOutcome(
            transaction: nil,
            events: events,
        )
    }
    
}
