import Foundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

actor ControlMessageSender {
    
    private let process: ProcessProfile
    private let account: MessagingAccountContext
    private let jobScheduler: JobScheduler
    private let extensionSession: ExtensionSessionChannel
    private let callSignaling: CallSignalingChannel
    private let messageStatusSynchronizer: MessageStatusSynchronizer
    private let signalCoordinator: SignalSessionCoordinator
    
    private var isRunning = false
    private var preKeyRefreshTask: Task<Void, Never>?
    
    init(
        account: MessagingAccountContext,
        process: ProcessProfile,
        jobScheduler: JobScheduler,
        extensionSession: ExtensionSessionChannel,
        callSignaling: CallSignalingChannel,
        signalCoordinator: SignalSessionCoordinator,
        messageStatusSynchronizer: MessageStatusSynchronizer,
    ) {
        self.process = process
        self.account = account
        self.jobScheduler = jobScheduler
        self.extensionSession = extensionSession
        self.callSignaling = callSignaling
        self.signalCoordinator = signalCoordinator
        self.messageStatusSynchronizer = messageStatusSynchronizer
    }
    
    func start() async {
        isRunning = true
        await jobScheduler.startControlWorkers()
    }
    
    func stop() async {
        isRunning = false
        let refresh = preKeyRefreshTask
        refresh?.cancel()
        async let stopJobs: Void = jobScheduler.stopControlWorkers()
        async let stopStatuses: Void = messageStatusSynchronizer.stop()
        await refresh?.value
        _ = await (stopJobs, stopStatuses)
    }
    
    func scheduleStatusRefresh() async {
        guard isRunning && process == .mainApp else {
            return
        }
        await messageStatusSynchronizer.scheduleRefresh(retryTransientErrors: true)
    }
    
    func enqueueAck(
        messageID: String,
        status: MessageStatus,
    ) async throws(MessagingEngineError) {
        do {
            try await jobScheduler.submitAcknowledgement(messageID: messageID, status: status)
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func flushAcks(deadline: ContinuousClock.Instant) async {
        await jobScheduler.flushAcknowledgements(deadline: deadline)
    }
    
    func refreshStatusOffset() async {
        await messageStatusSynchronizer.scheduleRefresh(retryTransientErrors: false).value
    }
    
    @discardableResult
    func schedulePreKeyRefresh(conversationID: String?) -> Task<Void, Never>? {
        guard isRunning else {
            return nil
        }
        if let preKeyRefreshTask {
            return preKeyRefreshTask
        }
        let task = Task {
            await signalCoordinator.refreshOneTimePreKeysIfNeeded(conversationID: conversationID)
            preKeyRefreshTask = nil
        }
        preKeyRefreshTask = task
        return task
    }
    
    func refreshOneTimePreKeysIfNeeded(conversationID: String?) async {
        await schedulePreKeyRefresh(conversationID: conversationID)?.value
    }
    
    func markConversationMessagesRead(
        conversationID: String,
        limit: Int,
    ) async throws(MessagingEngineError) -> [UserStore.ReadMessageReceipt] {
        do {
            return try await jobScheduler.markConversationMessagesRead(
                conversationID: conversationID,
                accountUserID: account.userID,
                limit: limit,
            )
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    @discardableResult
    func markMentionRead(
        conversationID: String,
        messageID: String,
    ) async throws(MessagingEngineError) -> Bool {
        do {
            return try await jobScheduler.markMentionRead(
                conversationID: conversationID,
                messageID: messageID,
            )
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func sendDeviceTransferCommand(
        _ content: String,
        conversationID: String,
        sessionID: String,
    ) async throws(MessagingEngineError) {
        try await extensionSession.sendDeviceTransferCommand(
            content,
            conversationID: conversationID,
            sessionID: sessionID,
        )
    }
    
    func sendWebRTCSignal(
        _ request: WebRTCSignalRequest,
        timeout: Duration,
    ) async throws(MessagingEngineError) {
        try await callSignaling.sendWebRTCSignal(request, timeout: timeout)
    }
    
    func enqueueWebRTCSignal(
        _ request: WebRTCSignalRequest,
    ) async throws(MessagingEngineError) {
        try await callSignaling.enqueueWebRTCSignal(request)
    }
    
    func setQueuedWebRTCSignalPolicy(
        _ policy: (@Sendable (MessageCategory) async -> Bool)?,
    ) async {
        await callSignaling.setQueuedSignalPolicy(policy)
    }
    
    func hasPendingCallJobs() async -> Bool {
        await callSignaling.hasPendingCallJobs()
    }
    
    func sendKrakenRequest(
        _ request: KrakenRequest,
        timeout: Duration,
    ) async throws(MessagingEngineError) -> BlazeMessageData {
        try await callSignaling.sendKrakenRequest(request, timeout: timeout)
    }
    
    func listKrakenPeers(
        conversationID: String,
        timeout: Duration,
    ) async throws(MessagingEngineError) -> [KrakenPeer] {
        try await callSignaling.listKrakenPeers(
            conversationID: conversationID,
            timeout: timeout,
        )
    }
    
    func turnServers() async throws(MessagingEngineError) -> [TURNServerResponse] {
        try await callSignaling.turnServers()
    }
    
    func ensureSenderKeysDistributed(
        conversationID: String,
        deadline: ContinuousClock.Instant?,
    ) async throws(MessagingEngineError) {
        guard !conversationID.isEmpty else {
            throw .invalidConversation(conversationID)
        }
        do {
            _ = try await signalCoordinator.ensureSenderKeysDistributed(
                conversationID: conversationID,
                deadline: deadline,
            )
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func requestResendSenderKey(
        conversationID: String,
        recipientID: String,
        messageID: String?,
        sessionID: String?,
    ) async throws(MessagingEngineError) {
        guard !conversationID.isEmpty else {
            throw .invalidConversation(conversationID)
        }
        guard !recipientID.isEmpty else {
            throw .invalidMessage("Recipient ID must not be empty")
        }
        do {
            let job = try Job.makePlainJSONControlJob(
                jobID: UUID().uuidString.lowercased(),
                action: .requestResendKey,
                conversationID: conversationID,
                recipientID: recipientID,
                sessionID: sessionID,
                payload: PlainJSONMessagePayload(
                    action: PlainDataAction.resendKey.rawValue,
                    messages: nil,
                    messageID: messageID,
                    ackMessages: nil,
                    content: nil,
                ),
            )
            try await jobScheduler.submit(job)
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
}
