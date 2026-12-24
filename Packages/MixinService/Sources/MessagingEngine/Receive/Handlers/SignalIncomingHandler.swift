import Foundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport
import os

struct SignalIncomingHandler: Sendable {
    
    private let userStore: UserStore
    private let signalStore: SignalStore
    private let signalEngine: SignalProtocolEngine
    private let conversationSynchronizer: ConversationSynchronizer
    private let jobScheduler: JobScheduler
    private let controlSender: ControlMessageSender
    private let logger: MixinLogger
    
    init(
        userStore: UserStore,
        signalStore: SignalStore,
        signalEngine: SignalProtocolEngine,
        conversationSynchronizer: ConversationSynchronizer,
        controlSender: ControlMessageSender,
        jobScheduler: JobScheduler,
        logger: MixinLogger,
    ) {
        self.userStore = userStore
        self.signalStore = signalStore
        self.signalEngine = signalEngine
        self.conversationSynchronizer = conversationSynchronizer
        self.jobScheduler = jobScheduler
        self.controlSender = controlSender
        self.logger = logger
    }
    
    func handle(context: IncomingMessageContext) async throws -> IncomingHandleOutcome {
        let data = context.blazeData
        let userStore = self.userStore
        let jobScheduler = self.jobScheduler
        let logger = self.logger
        let sessionID: String? = data.sessionID.isEmpty ? nil : data.sessionID
        let deviceID = SignalProtocolEngine.convertSessionIDToDeviceID(sessionID)
        let senderAddress = SignalAddress(name: data.userID, deviceID: deviceID).storageIdentifier
        let ratchetBefore = try await signalStore.ratchetSenderKeys.fetch(
            groupID: data.conversationID,
            senderID: senderAddress,
        )
        let attachRecoveryTrigger = ratchetBefore?.status == RatchetStatus.requesting.rawValue
        
        if data.category == MessageCategory.signalKey.rawValue {
            // Writing message history before installing the Sender Key would let a restart skip
            // a key that was never installed. Commit the key first. If the extension exits before
            // UserStore records history, the staged envelope will reach this branch again.
            //
            // Decrypting it twice can produce a libsignal duplicate error. The failure path could
            // then clear REQUESTING and leave older FAILED messages without a resend request.
            // A receipt for this message ID proves that this particular key distribution committed.
            // On replay, skip decryption and finish the history, READ ACK job and any resend work below.
            let alreadyApplied = try await signalStore.pendingSenderKeyReceiptExists(
                messageID: data.messageID,
                groupID: data.conversationID,
            )
            if !alreadyApplied {
                do {
                    _ = try await signalEngine.decryptMessage(
                        groupID: data.conversationID,
                        senderID: data.userID,
                        sessionID: sessionID,
                        category: data.category,
                        encodedData: data.dataBase64,
                    ) { _ in
                        try self.signalStore.recordPendingSenderKeyReceiptSync(
                            groupID: data.conversationID,
                            messageID: data.messageID,
                        )
                    }
                } catch let error as SignalProtocolError {
                    if case .storageFailed = error {
                        throw error
                    }
                    return try await handleDecryptionFailure(
                        error: error,
                        context: context,
                        sessionID: sessionID,
                        senderAddress: senderAddress,
                    )
                }
            }
            var transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: data.messageID,
                ackMessageID: data.messageID,
                ackStatus: .read,
            )
            let currentRatchet = try await signalStore.ratchetSenderKeys.fetch(
                groupID: data.conversationID,
                senderID: senderAddress,
            )
            let needsRecovery = attachRecoveryTrigger || currentRatchet?.status == RatchetStatus.requesting.rawValue
            if needsRecovery {
                let trigger = Job.makeRequestResendMessagesTriggerJob(
                    conversationID: data.conversationID,
                    userID: data.userID,
                    sessionID: sessionID,
                )
                transaction.jobs.append(trigger)
            }
            let events: [MessagingEvent] = data.userID == context.account.userID ? [] : [
                .senderKeyChanged(
                    conversationID: data.conversationID,
                    userID: data.userID,
                    sessionID: data.sessionID,
                ),
            ]
            return IncomingHandleOutcome(
                transaction: transaction,
                events: events,
            )
        }
        
        let committed = OSAllocatedUnfairLock(
            initialState: (
                saved: false,
                jobs: [Job](),
                postCommitSyncs: [IncomingContentMessageBuilder.PostCommitSyncRequirement](),
            ),
        )
        let decrypted: DecryptedSignalMessage
        do {
            decrypted = try await signalEngine.decryptMessage(
                groupID: data.conversationID,
                senderID: data.userID,
                sessionID: sessionID,
                category: data.category,
                encodedData: data.dataBase64,
            ) { decrypted in
                let built = try Self.buildCommittedTransaction(
                    context: context,
                    decrypted: decrypted,
                    sessionID: sessionID,
                    attachRecoveryTrigger: attachRecoveryTrigger,
                    userStore: userStore,
                    logger: logger,
                )
                let saved = try jobScheduler.submitDuringDecryption(built.transaction)
                committed.withLock { $0 = (saved, built.transaction.jobs, built.postCommitSyncs) }
            }
        } catch let signalError as SignalProtocolError {
            if MessagingEngineError.isLifecycleInterruption(signalError) {
                throw signalError
            }
            if case .storageFailed = signalError {
                throw signalError
            }
            return try await handleDecryptionFailure(
                error: signalError,
                context: context,
                sessionID: sessionID,
                senderAddress: senderAddress,
            )
        } catch {
            throw error
        }
        
        let result = committed.withLock { $0 }
        await jobScheduler.scheduleCommittedJobs(result.jobs)
        var postCommitActions: [IncomingPostCommitAction] = []
        for postCommitSync in result.postCommitSyncs {
            do {
                // Keep the decrypted message when its sticker or contact no longer exists.
                // FIXME: Surface the missing resource on the saved message for the UI.
                switch postCommitSync {
                case let .sticker(stickerID):
                    _ = try await conversationSynchronizer.syncStickerIfNeeded(stickerID: stickerID)
                case let .contactUser(userID):
                    _ = try await conversationSynchronizer.syncContactUserIfNeeded(userID: userID)
                case let .backgroundUsers(userIDs):
                    if result.saved {
                        postCommitActions.append(.syncUsers(userIDs))
                    }
                case let .backgroundStickers(stickerIDs):
                    if result.saved {
                        postCommitActions.append(.syncStickers(stickerIDs))
                    }
                case let .autoDownloadAudio(messageID):
                    if result.saved {
                        postCommitActions.append(.autoDownloadAudio(messageID: messageID))
                    }
                }
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    throw error
                }
            }
        }
        if result.saved && (data.expireIn > 0 || decrypted.resendMessageID != nil) {
            postCommitActions.append(.checkExpiredMessages)
        }
        var events: [MessagingEvent] = []
        let isSupportedContent = MessageCategory(rawValue: data.category).map {
            MessageCategory.supportedSignalContentCategories.contains($0)
        } ?? false
        if isSupportedContent, result.saved {
            if let resendMessageID = decrypted.resendMessageID {
                events.append(
                    .messageRedecrypted(
                        messageID: resendMessageID,
                        conversationID: data.conversationID,
                        origin: context.eventOrigin,
                    ),
                )
            } else {
                events.append(
                    .messageInserted(
                        messageID: data.messageID,
                        conversationID: data.conversationID,
                        origin: context.eventOrigin,
                    ),
                )
            }
        }
        
        if !attachRecoveryTrigger {
            do {
                let ratchetAfter = try await signalStore.ratchetSenderKeys.fetch(
                    groupID: data.conversationID,
                    senderID: senderAddress,
                )
                if ratchetAfter?.status == RatchetStatus.requesting.rawValue {
                    let triggerJob = Job.makeRequestResendMessagesTriggerJob(
                        conversationID: data.conversationID,
                        userID: data.userID,
                        sessionID: sessionID,
                    )
                    try await jobScheduler.submit(triggerJob)
                }
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    throw error
                }
                logger.warning(
                    category: "SignalIncomingHandler",
                    message: "Post-decrypt recovery trigger check failed; preserving ratchet marker",
                    metadata: [
                        "conversationID": data.conversationID,
                        "messageID": data.messageID,
                        "error": "\(error)",
                    ],
                )
            }
        }
        
        return IncomingHandleOutcome(
            transaction: nil,
            events: events,
            postCommitActions: postCommitActions,
        )
    }
    
    private func handleDecryptionFailure(
        error: SignalProtocolError,
        context: IncomingMessageContext,
        sessionID: String?,
        senderAddress: String,
    ) async throws -> IncomingHandleOutcome {
        let data = context.blazeData
        logger.warning(
            category: "SignalIncomingHandler",
            message: "Signal decryption failed",
            metadata: [
                "messageID": data.messageID,
                "conversationID": data.conversationID,
                "category": data.category,
                "error": "\(error)",
            ],
        )
        
        if let resendMessageID = SignalProtocolEngine.peekResendMessageID(from: data.dataBase64),
           !resendMessageID.isEmpty
        {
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
        
        if data.category == MessageCategory.signalKey.rawValue {
            try await signalStore.ratchetSenderKeys.delete(
                groupID: data.conversationID,
                senderID: senderAddress,
            )
            await controlSender.schedulePreKeyRefresh(conversationID: data.conversationID)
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
        
        let isSupportedContent = MessageCategory(rawValue: data.category).map {
            MessageCategory.supportedSignalContentCategories.contains($0)
        } ?? false
        guard isSupportedContent else {
            logger.debug(
                category: "SignalIncomingHandler",
                message: "Dropping unimplemented SIGNAL category after decryption error",
                metadata: [
                    "category": data.category,
                    "messageID": data.messageID,
                ],
            )
            let transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: nil,
                ackMessageID: data.messageID,
                ackStatus: .delivered,
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
        
        let existingRatchet = try await signalStore.ratchetSenderKeys.fetch(
            groupID: data.conversationID,
            senderID: senderAddress,
        )
        var jobs: [Job] = [
            Job.makeAckJob(messageID: data.messageID, status: .delivered),
        ]
        if existingRatchet == nil {
            let resendKeyJob = try Job.makePlainJSONControlJob(
                jobID: "request-resend-key:\(data.conversationID):\(data.userID):\(data.sessionID)",
                action: .requestResendKey,
                conversationID: data.conversationID,
                recipientID: data.userID,
                sessionID: sessionID,
                payload: PlainJSONMessagePayload(
                    action: PlainDataAction.resendKey.rawValue,
                    messages: nil,
                    messageID: data.messageID,
                    ackMessages: nil,
                    content: nil,
                ),
            )
            jobs.append(resendKeyJob)
        }
        
        let failedMessage = Message(
            messageID: data.messageID,
            conversationID: data.conversationID,
            userID: data.userID,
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
            status: MessageStatus.failed.rawValue,
            action: nil,
            participantID: nil,
            snapshotID: nil,
            name: nil,
            stickerID: nil,
            sharedUserID: nil,
            quoteMessageID: data.quoteMessageID.isEmpty ? nil : data.quoteMessageID,
            quoteContent: nil,
            createdAt: data.createdAt,
            albumID: nil,
            caption: nil,
        )
        let transaction = UserStore.IncomingMessageTransaction(
            participantSessionToEnsure: context.participantSessionToEnsure,
            message: failedMessage,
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
            jobs: jobs,
        )
        let saved = try await jobScheduler.submit(transaction)
        
        await controlSender.schedulePreKeyRefresh(conversationID: data.conversationID)
        
        return IncomingHandleOutcome(
            transaction: nil,
            events: saved ? [
                .messageInserted(
                    messageID: data.messageID,
                    conversationID: data.conversationID,
                    origin: context.eventOrigin,
                ),
            ] : [],
        )
    }
    
    private static func buildCommittedTransaction(
        context: IncomingMessageContext,
        decrypted: DecryptedSignalMessage,
        sessionID: String?,
        attachRecoveryTrigger: Bool,
        userStore: UserStore,
        logger: MixinLogger,
    ) throws -> (
        transaction: UserStore.IncomingMessageTransaction,
        postCommitSyncs: [IncomingContentMessageBuilder.PostCommitSyncRequirement],
    ) {
        let data = context.blazeData
        let recoveryTriggerJob: Job? = attachRecoveryTrigger
            ? Job.makeRequestResendMessagesTriggerJob(
                conversationID: data.conversationID,
                userID: data.userID,
                sessionID: sessionID,
            )
            : nil
        
        let isSupportedContent = MessageCategory(rawValue: data.category).map {
            MessageCategory.supportedSignalContentCategories.contains($0)
        } ?? false
        guard isSupportedContent else {
            logger.debug(
                category: "SignalIncomingHandler",
                message: "Dropping unimplemented SIGNAL category",
                metadata: [
                    "category": data.category,
                    "messageID": data.messageID,
                ],
            )
            let isRedecrypt = decrypted.resendMessageID != nil
            var transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: isRedecrypt ? data.messageID : nil,
                ackMessageID: data.messageID,
                ackStatus: isRedecrypt ? .read : .delivered,
            )
            if let recoveryTriggerJob {
                transaction.jobs.append(recoveryTriggerJob)
            }
            return (transaction, [])
        }
        
        let isRedecrypt = decrypted.resendMessageID != nil
        let targetMessageID = decrypted.resendMessageID ?? data.messageID
        let senderID = isRedecrypt ? data.userID : data.senderID
        let built = try IncomingContentMessageBuilder.buildSyncForSignal(
            context: context,
            plaintext: decrypted.plaintext,
            targetMessageID: targetMessageID,
            senderID: senderID,
            userStore: userStore,
            logger: logger,
        )
        let ackStatus: MessageStatus = isRedecrypt ? .read : .delivered
        let historyMessageID: String? = isRedecrypt ? data.messageID : nil
        var jobs: [Job] = [
            Job.makeAckJob(messageID: data.messageID, status: ackStatus),
        ]
        if let recoveryTriggerJob {
            jobs.append(recoveryTriggerJob)
        }
        let transaction = UserStore.IncomingMessageTransaction(
            participantSessionToEnsure: context.participantSessionToEnsure,
            message: built.message,
            isRedecrypt: isRedecrypt,
            transcriptMessages: built.transcriptMessages,
            mentionsJSON: built.mentions?.mentionsJSON,
            mentionsHasRead: built.mentions?.hasRead ?? false,
            accountUserID: context.account.userID,
            expireIn: data.expireIn,
            historyMessageID: historyMessageID,
            recalledMessageID: nil,
            recalledActorUserID: nil,
            readMessageIDs: [],
            readExpireAtByMessageID: [:],
            mentionReadMessageIDs: [],
            pinMutation: nil,
            systemMutations: [],
            resendRecords: [],
            jobs: jobs,
        )
        return (transaction, built.postCommitSyncs)
    }
    
}
