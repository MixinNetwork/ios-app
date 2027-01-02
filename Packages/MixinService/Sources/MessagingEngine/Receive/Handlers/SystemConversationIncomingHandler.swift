import Foundation
import MixinFoundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

struct SystemConversationIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [.systemConversation]
    
    private let userStore: UserStore
    private let signalEngine: SignalProtocolEngine
    private let conversationSynchronizer: ConversationSynchronizer
    private let cryptoGate: ConversationCryptoGate
    private let jobScheduler: JobScheduler
    private let logger: MixinLogger
    
    init(
        userStore: UserStore,
        signalEngine: SignalProtocolEngine,
        conversationSynchronizer: ConversationSynchronizer,
        cryptoGate: ConversationCryptoGate,
        jobScheduler: JobScheduler,
        logger: MixinLogger,
    ) {
        self.userStore = userStore
        self.signalEngine = signalEngine
        self.conversationSynchronizer = conversationSynchronizer
        self.cryptoGate = cryptoGate
        self.jobScheduler = jobScheduler
        self.logger = logger
    }
    
    func handle(context: IncomingMessageContext) async throws -> IncomingHandleOutcome {
        let data = context.blazeData
        guard let decoded = Data(base64URLEncoded: data.dataBase64),
              let payload = try? JSONDecoder.default.decode(SystemConversationMessagePayload.self, from: decoded)
        else {
            logger.debug(
                category: "SystemConversationIncomingHandler",
                message: "Dropping malformed SYSTEM_CONVERSATION payload",
                metadata: ["messageID": data.messageID],
            )
            return IncomingHandleOutcome(
                transaction: IncomingHandleOutcome.emptyTransaction(
                    participantSessionToEnsure: context.participantSessionToEnsure,
                    historyMessageID: data.messageID,
                    ackMessageID: data.messageID,
                    ackStatus: .read,
                ),
                events: [],
            )
        }
        
        if payload.action != SystemConversationAction.update.rawValue {
            let isJoining = payload.action == SystemConversationAction.add.rawValue
                || payload.action == SystemConversationAction.join.rawValue
            _ = try await conversationSynchronizer.ensureConversationExistsForIncoming(
                conversationID: data.conversationID,
                senderID: data.userID,
                createdAt: data.createdAt,
                isRejoining: isJoining && payload.participantID == context.account.userID,
            )
        }
        
        let actorUserID = payload.userID ?? data.userID
        if actorUserID == ConversationSynchronizer.systemUserID {
            try await userStore.users.insertSystemUserIfAbsent()
        }
        
        var message = Message(
            messageID: data.messageID,
            conversationID: data.conversationID,
            userID: actorUserID,
            category: data.category,
            content: "",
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
            action: payload.action,
            participantID: payload.participantID,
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
        
        switch payload.action {
        case SystemConversationAction.add.rawValue, SystemConversationAction.join.rawValue:
            guard let participantID = payload.participantID,
                  !participantID.isEmpty,
                  participantID != ConversationSynchronizer.systemUserID
            else {
                return IncomingHandleOutcome(
                    transaction: IncomingHandleOutcome.emptyTransaction(
                        participantSessionToEnsure: context.participantSessionToEnsure,
                        historyMessageID: data.messageID,
                        ackMessageID: data.messageID,
                        ackStatus: .read,
                    ),
                    events: [],
                )
            }
            let participantStatus = try await conversationSynchronizer.syncUserForParticipant(
                userID: participantID,
            )
            var mutations: [UserStore.IncomingSystemMutation] = [
                .saveParticipant(
                    Participant(
                        conversationID: data.conversationID,
                        userID: participantID,
                        role: "",
                        status: participantStatus.rawValue,
                        createdAt: data.updatedAt,
                    ),
                ),
            ]
            var jobs: [Job] = [
                Job.makeAckJob(messageID: data.messageID, status: .read),
            ]
            if participantID != context.account.userID {
                do {
                    let fetchedSessions = try await conversationSynchronizer.fetchUserSessions(
                        userIDs: [participantID],
                    )
                    let now = Date().rfc3339String()
                    let sessions = fetchedSessions.map { session in
                        ParticipantSession(
                            conversationID: data.conversationID,
                            userID: session.userID,
                            sessionID: session.sessionID,
                            sentToServer: nil,
                            createdAt: now,
                            publicKey: session.publicKey,
                        )
                    }
                    if !sessions.isEmpty {
                        mutations.append(.saveParticipantSessions(sessions))
                    }
                } catch {
                    if MessagingEngineError.isLifecycleInterruption(error) {
                        throw error
                    }
                    jobs.append(
                        Job.makeRefreshSessionJob(
                            conversationID: data.conversationID,
                            userID: participantID,
                            sessionID: data.sessionID.isEmpty ? nil : data.sessionID,
                        ),
                    )
                }
            }
            let transaction = UserStore.IncomingMessageTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                message: message,
                isRedecrypt: false,
                transcriptMessages: [],
                mentionsJSON: nil,
                mentionsHasRead: false,
                accountUserID: context.account.userID,
                expireIn: 0,
                historyMessageID: nil,
                recalledMessageID: nil,
                recalledActorUserID: nil,
                readMessageIDs: [],
                readExpireAtByMessageID: [:],
                mentionReadMessageIDs: [],
                pinMutation: nil,
                systemMutations: mutations,
                resendRecords: [],
                jobs: jobs,
            )
            let saved = try await jobScheduler.submit(transaction)
            if participantID == context.account.userID {
                await conversationSynchronizer.scheduleRefreshConversation(
                    conversationID: data.conversationID,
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
            events.append(.groupParticipantsChanged(conversationID: data.conversationID))
            return IncomingHandleOutcome(
                transaction: nil,
                events: events,
            )
            
        case SystemConversationAction.remove.rawValue, SystemConversationAction.exit.rawValue:
            guard let participantID = payload.participantID,
                  !participantID.isEmpty,
                  participantID != ConversationSynchronizer.systemUserID
            else {
                return IncomingHandleOutcome(
                    transaction: IncomingHandleOutcome.emptyTransaction(
                        participantSessionToEnsure: context.participantSessionToEnsure,
                        historyMessageID: data.messageID,
                        ackMessageID: data.messageID,
                        ackStatus: .read,
                    ),
                    events: [],
                )
            }
            if participantID == context.account.userID {
                var transaction = IncomingHandleOutcome.emptyTransaction(
                    participantSessionToEnsure: context.participantSessionToEnsure,
                    historyMessageID: data.messageID,
                    ackMessageID: data.messageID,
                    ackStatus: .read,
                )
                transaction.systemMutations = [
                    .exitGroup(
                        conversationID: data.conversationID,
                        userID: context.account.userID,
                    ),
                ]
                return IncomingHandleOutcome(
                    transaction: transaction,
                    events: [
                        .groupParticipantsChanged(conversationID: data.conversationID),
                        .conversationStatusChanged(
                            conversationID: data.conversationID,
                            status: .quit,
                        ),
                    ],
                )
            }
            let transaction = UserStore.IncomingMessageTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                message: message,
                isRedecrypt: false,
                transcriptMessages: [],
                mentionsJSON: nil,
                mentionsHasRead: false,
                accountUserID: context.account.userID,
                expireIn: 0,
                historyMessageID: nil,
                recalledMessageID: nil,
                recalledActorUserID: nil,
                readMessageIDs: [],
                readExpireAtByMessageID: [:],
                mentionReadMessageIDs: [],
                pinMutation: nil,
                systemMutations: [
                    .removeParticipant(
                        conversationID: data.conversationID,
                        userID: participantID,
                    ),
                ],
                resendRecords: [],
                jobs: [Job.makeAckJob(messageID: data.messageID, status: .read)],
            )
            let signalEngine = self.signalEngine
            let jobScheduler = self.jobScheduler
            let saved = try await cryptoGate.withLock(conversationID: data.conversationID) {
                try await signalEngine.clearSenderKey(
                    groupID: data.conversationID,
                    senderID: context.account.userID,
                    deviceID: SignalProtocolEngine.defaultDeviceID,
                )
                return try await jobScheduler.submit(transaction)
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
                .senderKeyChanged(
                    conversationID: data.conversationID,
                    userID: context.account.userID,
                    sessionID: "",
                ),
            )
            events.append(.groupParticipantsChanged(conversationID: data.conversationID))
            return IncomingHandleOutcome(
                transaction: nil,
                events: events,
            )
            
        case SystemConversationAction.create.rawValue:
            _ = try await conversationSynchronizer.syncUserForParticipant(userID: actorUserID)
            let transaction = UserStore.IncomingMessageTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                message: message,
                isRedecrypt: false,
                transcriptMessages: [],
                mentionsJSON: nil,
                mentionsHasRead: false,
                accountUserID: context.account.userID,
                expireIn: 0,
                historyMessageID: nil,
                recalledMessageID: nil,
                recalledActorUserID: nil,
                readMessageIDs: [],
                readExpireAtByMessageID: [:],
                mentionReadMessageIDs: [],
                pinMutation: nil,
                systemMutations: [
                    .updateConversationOwner(
                        conversationID: data.conversationID,
                        ownerID: actorUserID,
                    ),
                ],
                resendRecords: [],
                jobs: [Job.makeAckJob(messageID: data.messageID, status: .read)],
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [
                    .messageInserted(
                        messageID: data.messageID,
                        conversationID: data.conversationID,
                        origin: context.eventOrigin,
                    ),
                    .groupParticipantsChanged(conversationID: data.conversationID),
                ],
            )
            
        case SystemConversationAction.role.rawValue:
            guard let participantID = payload.participantID,
                  !participantID.isEmpty,
                  participantID != ConversationSynchronizer.systemUserID
            else {
                return IncomingHandleOutcome(
                    transaction: IncomingHandleOutcome.emptyTransaction(
                        participantSessionToEnsure: context.participantSessionToEnsure,
                        historyMessageID: data.messageID,
                        ackMessageID: data.messageID,
                        ackStatus: .read,
                    ),
                    events: [],
                )
            }
            let role = payload.role ?? ""
            let shouldInsertMessage = !role.isEmpty
            let transaction = UserStore.IncomingMessageTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                message: shouldInsertMessage ? message : nil,
                isRedecrypt: false,
                transcriptMessages: [],
                mentionsJSON: nil,
                mentionsHasRead: false,
                accountUserID: context.account.userID,
                expireIn: 0,
                historyMessageID: shouldInsertMessage ? nil : data.messageID,
                recalledMessageID: nil,
                recalledActorUserID: nil,
                readMessageIDs: [],
                readExpireAtByMessageID: [:],
                mentionReadMessageIDs: [],
                pinMutation: nil,
                systemMutations: [
                    .updateParticipantRole(
                        conversationID: data.conversationID,
                        userID: participantID,
                        role: role,
                    ),
                ],
                resendRecords: [],
                jobs: [Job.makeAckJob(messageID: data.messageID, status: .read)],
            )
            var events: [MessagingEvent] = []
            if shouldInsertMessage {
                events.append(
                    .messageInserted(
                        messageID: data.messageID,
                        conversationID: data.conversationID,
                        origin: context.eventOrigin,
                    ),
                )
            }
            events.append(.groupParticipantsChanged(conversationID: data.conversationID))
            return IncomingHandleOutcome(
                transaction: transaction,
                events: events,
            )
            
        case SystemConversationAction.update.rawValue:
            if let participantID = payload.participantID,
               !participantID.isEmpty,
               participantID != ConversationSynchronizer.systemUserID
            {
                await conversationSynchronizer.scheduleRefreshUsers(ids: [participantID])
            } else {
                await conversationSynchronizer.scheduleRefreshConversation(
                    conversationID: data.conversationID,
                )
            }
            return IncomingHandleOutcome(
                transaction: IncomingHandleOutcome.emptyTransaction(
                    participantSessionToEnsure: context.participantSessionToEnsure,
                    historyMessageID: data.messageID,
                    ackMessageID: data.messageID,
                    ackStatus: .read,
                ),
                events: [],
            )
            
        case SystemConversationAction.expire.rawValue:
            let expireIn = payload.expireIn ?? 0
            message.content = "\(expireIn)"
            let transaction = UserStore.IncomingMessageTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                message: message,
                isRedecrypt: false,
                transcriptMessages: [],
                mentionsJSON: nil,
                mentionsHasRead: false,
                accountUserID: context.account.userID,
                expireIn: expireIn,
                historyMessageID: nil,
                recalledMessageID: nil,
                recalledActorUserID: nil,
                readMessageIDs: [],
                readExpireAtByMessageID: [:],
                mentionReadMessageIDs: [],
                pinMutation: nil,
                systemMutations: [
                    .updateConversationExpireIn(
                        conversationID: data.conversationID,
                        expireIn: expireIn,
                    ),
                ],
                resendRecords: [],
                jobs: [Job.makeAckJob(messageID: data.messageID, status: .read)],
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [
                    .messageInserted(
                        messageID: data.messageID,
                        conversationID: data.conversationID,
                        origin: context.eventOrigin,
                    ),
                    .conversationExpireInChanged(
                        conversationID: data.conversationID,
                        expireIn: expireIn,
                    ),
                ],
            )
            
        default:
            let transaction = UserStore.IncomingMessageTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                message: message,
                isRedecrypt: false,
                transcriptMessages: [],
                mentionsJSON: nil,
                mentionsHasRead: false,
                accountUserID: context.account.userID,
                expireIn: payload.expireIn ?? 0,
                historyMessageID: nil,
                recalledMessageID: nil,
                recalledActorUserID: nil,
                readMessageIDs: [],
                readExpireAtByMessageID: [:],
                mentionReadMessageIDs: [],
                pinMutation: nil,
                systemMutations: [],
                resendRecords: [],
                jobs: [Job.makeAckJob(messageID: data.messageID, status: .read)],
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
    }
    
}
