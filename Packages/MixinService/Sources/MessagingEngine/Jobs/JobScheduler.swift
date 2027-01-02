import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport
import os

/// Persists messaging jobs before waking their consumers. Each consumer retains its own
/// transport, retry policy and process-specific limits.
actor JobScheduler {
    
    private let userStore: UserStore
    private let userDefaults: AccountUserDefaults
    private let ackDispatcher: AckDispatcher
    private let signalControl: SignalControlChannel
    private let extensionSession: ExtensionSessionChannel
    private let callSignaling: CallSignalingChannel
    
    private let webSocketClient: WebSocketClient
    private let eventBus: MessagingEventBus
    
    private struct WeakPhase4Schedulers {
        weak var attachment: AttachmentTransferPipeline?
        weak var expired: ExpiredMessageScheduler?
    }
    
    private weak var outgoing: SendPipeline?
    private let phase4Schedulers = OSAllocatedUnfairLock(initialState: WeakPhase4Schedulers())
    
    init(
        userStore: UserStore,
        userDefaults: AccountUserDefaults,
        ackDispatcher: AckDispatcher,
        signalControl: SignalControlChannel,
        extensionSession: ExtensionSessionChannel,
        callSignaling: CallSignalingChannel,
        webSocketClient: WebSocketClient,
        eventBus: MessagingEventBus,
    ) {
        self.userStore = userStore
        self.userDefaults = userDefaults
        self.ackDispatcher = ackDispatcher
        self.signalControl = signalControl
        self.extensionSession = extensionSession
        self.callSignaling = callSignaling
        self.webSocketClient = webSocketClient
        self.eventBus = eventBus
    }
    
    func startControlWorkers() async {
        await ackDispatcher.start()
        await signalControl.start(scheduler: self)
        await extensionSession.start()
        await callSignaling.start()
    }
    
    func stopControlWorkers() async {
        async let acks: Void = ackDispatcher.stop()
        async let signal: Void = signalControl.stop()
        async let session: Void = extensionSession.stop()
        async let calls: Void = callSignaling.stop()
        _ = await (acks, signal, session, calls)
    }
    
    func onWebSocketConnected() async {
        let attachment = phase4Schedulers.withLock { $0.attachment }
        await outgoing?.resumeAfterReconnection()
        await attachment?.wakeUploads()
        await ackDispatcher.wake(resumeAfterAuthenticationFailure: true)
        await signalControl.resumeAfterReconnection()
        await extensionSession.wake()
        await callSignaling.resumeAfterReconnection()
    }
    
    func flushAcknowledgements(deadline: ContinuousClock.Instant) async {
        await ackDispatcher.flush(deadline: deadline)
    }
    
    func startOutgoingWorker(_ pipeline: SendPipeline) async {
        outgoing = pipeline
        await pipeline.startContinuousDrain()
    }
    
    func wakeOutgoingAfterAttachmentUpload() async {
        await webSocketClient.wakeForOutgoingMessage()
        await outgoing?.wake()
    }
    
    nonisolated func attachPhase4Schedulers(
        attachmentPipeline: AttachmentTransferPipeline?,
        expiredMessageScheduler: ExpiredMessageScheduler?,
    ) {
        phase4Schedulers.withLock { state in
            state.attachment = attachmentPipeline
            state.expired = expiredMessageScheduler
        }
    }
    
    func submitAcknowledgement(messageID: String, status: MessageStatus) async throws(StorageError) {
        try await submit(Job.makeAckJob(messageID: messageID, status: status))
    }
    
    func submit(_ job: Job) async throws(StorageError) {
        try await userStore.jobs.insertIfAbsent(job)
        await scheduleCommittedJobs([job])
    }
    
    func submit(_ transaction: UserStore.IncomingMessageTransaction) async throws(StorageError) -> Bool {
        let saved = try await userStore.applyIncomingMessageTransaction(transaction)
        await scheduleCommittedJobs(transaction.jobs)
        return saved
    }
    
    // Called inside the synchronous Signal decrypt transaction. The caller schedules the
    // committed jobs after decryptMessage returns, outside both database transactions.
    nonisolated func submitDuringDecryption(_ transaction: UserStore.IncomingMessageTransaction) throws(StorageError) -> Bool {
        try userStore.applyIncomingMessageTransactionSync(transaction)
    }
    
    func replace(_ job: Job, with replacements: [Job]) async throws(StorageError) {
        try await userStore.jobs.replaceJob(id: job.jobID, with: replacements)
        await scheduleCommittedJobs(replacements)
    }
    
    func markConversationMessagesRead(
        conversationID: String,
        accountUserID: String,
        limit: Int,
    ) async throws(StorageError) -> [UserStore.ReadMessageReceipt] {
        let activeSessionID: String?
        if let id = userDefaults.account[.extensionSession], !id.isEmpty {
            activeSessionID = id
        } else {
            activeSessionID = nil
        }
        let receipts = try await userStore.markConversationMessagesRead(
            conversationID: conversationID,
            accountUserID: accountUserID,
            limit: limit,
        ) { receipts in
            var jobs = try Job.makeBatchReadAckJobs(receipts: receipts)
            if let activeSessionID {
                let sessionJobs = try Job.makeBatchSessionReadJobs(
                    conversationID: conversationID,
                    accountUserID: accountUserID,
                    sessionID: activeSessionID,
                    receipts: receipts,
                )
                jobs.append(contentsOf: sessionJobs)
            }
            return jobs
        }
        if !receipts.isEmpty {
            await eventBus.emit(.conversationMarkedRead(conversationID: conversationID))
            await ackDispatcher.wake(resumeAfterAuthenticationFailure: false)
            if activeSessionID != nil {
                await extensionSession.wake()
            }
            if receipts.contains(where: { $0.expireAt != nil }) {
                let expired = phase4Schedulers.withLock { $0.expired }
                await expired?.scheduleCheck()
            }
        }
        return receipts
    }
    
    func markMentionRead(
        conversationID: String,
        messageID: String,
    ) async throws(StorageError) -> Bool {
        let sessionJob: Job?
        if userDefaults.account.isDesktopLoggedIn {
            sessionJob = Job.makeSessionReadJob(
                conversationID: conversationID,
                messageID: messageID,
                status: MessageMentionStatus.mentionRead.rawValue,
            )
        } else {
            sessionJob = nil
        }
        let updated = try await userStore.markMentionRead(
            messageID: messageID,
            extensionSessionJob: sessionJob,
        )
        if updated {
            if sessionJob != nil {
                await extensionSession.wake()
            }
            await eventBus.emit(.mentionsMarkedRead(messageIDs: [messageID]))
        }
        return updated
    }
    
    func submitOutgoing(
        message: Message,
        transcriptMessages: [TranscriptMessage],
        recipientID: String?,
        botRecipientID: String?,
        outgoingData: String?,
        requiresUpload: Bool,
        mentionsJSON: Data?,
        expireIn: Int64,
        silentNotification: Bool,
    ) async throws -> (message: Message, inserted: Bool) {
        let isTranscript = message.category.hasSuffix("_TRANSCRIPT")
        let result = try await userStore.insertOutgoingMessageAndJobIfAbsent(
            message: message,
            transcriptMessages: transcriptMessages,
            mentionsJSON: mentionsJSON,
            expireIn: expireIn,
            newContactOwnerID: recipientID,
            makeJob: { resolvedExpireIn in
                if requiresUpload {
                    Job.makeUploadAttachmentJob(
                        messageID: message.messageID,
                        isTranscript: isTranscript,
                    )
                } else {
                    try Job.makeOutgoingMessageJob(
                        messageID: message.messageID,
                        conversationID: message.conversationID,
                        category: message.category,
                        data: outgoingData,
                        botRecipientID: botRecipientID,
                        quoteMessageID: message.quoteMessageID,
                        silentNotification: silentNotification,
                        expireIn: resolvedExpireIn,
                    )
                }
            },
        )
        if result.inserted {
            await eventBus.emit(
                .messageInserted(
                    messageID: message.messageID,
                    conversationID: message.conversationID,
                    origin: .local,
                ),
            )
            let (attachment, expired) = phase4Schedulers.withLock { ($0.attachment, $0.expired) }
            if requiresUpload {
                await attachment?.wakeUploads()
            } else {
                await webSocketClient.wakeForOutgoingMessage()
                await outgoing?.wake()
            }
            if expireIn > 0 {
                await expired?.scheduleCheck()
            }
        }
        return result
    }
    
    func submitRecall(
        messageID: String,
        conversationID: String,
        actorUserID: String,
        recallJob: Job,
    ) async throws(StorageError) -> (message: Message, transcriptChildIDs: [String])? {
        guard let target = try await userStore.recallOutgoingMessage(
            messageID: messageID,
            conversationID: conversationID,
            actorUserID: actorUserID,
            recallJob: recallJob,
        ) else {
            return nil
        }
        try? await PinBannerSupport.clearBannerIfMatching(
            referencedMessageIDs: [messageID],
            conversationID: conversationID,
            userStore: userStore,
            userDefaults: userDefaults,
        )
        await eventBus.emit(
            .messageRecalled(
                messageID: messageID,
                conversationID: conversationID,
                actorUserID: actorUserID,
            ),
        )
        await webSocketClient.wakeForOutgoingMessage()
        await outgoing?.wake()
        return target
    }
    
    func submitPinUpdate(
        pinMutation: UserStore.IncomingPinMutation,
        noticeMessages: [Message],
        noticeMentions: [UserStore.IncomingMessageMention],
        pinJob: Job,
    ) async throws(StorageError) {
        try await userStore.applyOutgoingPinMessages(
            pinMutation: pinMutation,
            noticeMessages: noticeMessages,
            noticeMentions: noticeMentions,
            pinJob: pinJob,
        )
        await webSocketClient.wakeForOutgoingMessage()
        await outgoing?.wake()
    }
    
    func scheduleCommittedJobs(_ jobs: [Job]) async {
        let actions = Set(jobs.compactMap { Job.Action(rawValue: $0.action) })
        if !actions.isDisjoint(with: [.sendAckMessage, .sendAckMessages, .sendDeliveredAckMessage]) {
            await ackDispatcher.wake(resumeAfterAuthenticationFailure: false)
        }
        if !actions.isDisjoint(with: [.requestResendKey, .requestResendMessages, .resendKey, .sendNoKey, .refreshSession]) {
            await signalControl.wake()
        }
        if !actions.isDisjoint(with: [.sendSessionMessage, .sendSessionMessages]) {
            await extensionSession.wake()
        }
        let attachment = phase4Schedulers.withLock { $0.attachment }
        if !actions.isDisjoint(with: [.sendMessage, .resendMessage]) {
            await outgoing?.wake()
        }
        if !actions.isDisjoint(with: [.uploadAttachment, .uploadTranscriptAttachment]) {
            await attachment?.wakeUploads()
        }
        if actions.contains(.recoverAttachment) {
            await attachment?.wakeRecovery()
        }
    }
    
}
