import Foundation
import WebRTC
import MixinClient

@MainActor
final class CallService {
    
    private struct SyncVoIPTokenTask: ManagedTask {
        
        static let taskKey = "sync-voip-token"
        
        let key = Self.taskKey
        let priority: TaskPriority = .utility
        let requirements: TaskRequirements = [.network]
        let retryPolicy = ManagedTaskQueue.RetryPolicy(
            maxAttempts: nil,
            shouldRetry: { !MixinClientError.isLifecycleInterruption($0) },
        )
        
        let client: MixinClient
        let tokenValue: String
        let isRemoval: Bool
        
        func run(in context: Void) async throws {
            _ = try await client.http.updateSession(
                notificationToken: nil,
                voipToken: tokenValue,
                deviceCheckToken: nil,
            )
            if isRemoval {
                client.logs.call.info(category: "CallService", message: "PushKit invalidated")
            } else {
                client.logs.call.info(category: "CallService", message: "PushKit registered")
            }
        }
        
    }
    
    private struct CallEntry {
        let id: UUID
        let key: CallKey
        let call: Call
        let keepAlive: ProcessKeepAliveToken?
    }
    
    private struct PendingOfferEntry {
        var signal: IncomingCallSignal
        var task: Task<Void, Never>
        var candidates: [IncomingCallSignal]
    }
    
    private struct SignalTask {
        let id: UUID
        let task: Task<Void, Never>
    }
    
    private enum IncomingCallReportResult {
        case ringing
        case blocked
    }
    
    private static let listPendingMessageDelay: Duration = .seconds(2)
    private static let voipTokenRemoveValue = "REMOVE"
    
    nonisolated let client: MixinClient
    nonisolated let membersManager: GroupCallMembersManager
    
    weak var presenter: CallPresenter?
    
    var audioOutput: CallAudioOutput {
        callHost.audioController.audioOutput
    }
    
    var hasCall: Bool {
        !entries.isEmpty
    }
    
    var activeCallUUID: UUID? {
        activeCallID
    }
    
    private let callHost: CallHost
    
    private var entries: [UUID: CallEntry] = [:]
    private var activeCallID: UUID? {
        didSet {
            guard activeCallID != oldValue else {
                return
            }
            let activeCall = activeCallID.flatMap { entries[$0]?.call }
            presenter?.didChangeActiveCall(activeCall)
        }
    }
    
    private var pendingOffers: [UUID: PendingOfferEntry] = [:]
    private var signalTasks: [CallKey: SignalTask] = [:]
    private var handledCallIDs: Set<UUID> = []
    private var endedCallIDs: Set<UUID> = []
    private var currentUserItem: UserItem?
    private var runTask: Task<Void, Never>?
    private var pendingDrainTask: Task<Void, Never>?
    private var voipTokenSyncTask: Task<Void, Never>?
    private var isStartingOutgoingCall = false
    private var isInvalidated = false
    
    init(
        client: MixinClient,
        callHost: CallHost,
    ) {
        self.client = client
        self.callHost = callHost
        self.membersManager = GroupCallMembersManager(client: client)
        // Subscribe before returning, events emitted earlier than that are lost
        let messagingEvents = client.eventsSync()
        let voipTokenState = callHost.attach(service: self)
        
        self.runTask = Task { [weak self, client] in
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    for await account in await client.accountUpdates() {
                        guard !Task.isCancelled else {
                            return
                        }
                        await self?.handleAccountUpdate(account)
                    }
                }
                group.addTask {
                    for await event in messagingEvents {
                        guard !Task.isCancelled else {
                            return
                        }
                        await self?.handleMessagingEvent(event)
                    }
                }
                group.addTask {
                    for await event in await client.lifecycleEvents() {
                        guard !Task.isCancelled else {
                            return
                        }
                        await self?.handleLifecycleEvent(event)
                    }
                }
            }
        }
        
        syncVoIPTokenIfNeeded(voipTokenState)
        client.setQueuedWebRTCSignalPolicy { [weak self] category in
            switch category {
            case .webRTCAudioOffer, .webRTCAudioAnswer, .webRTCICECandidate:
                await self?.hasCall ?? false
            default:
                true
            }
        }
        schedulePendingSignalDrain()
    }
    
    func hasHandledCall(uuid: UUID) -> Bool {
        handledCallIDs.contains(uuid)
    }
    
    func invalidate() async {
        guard !isInvalidated else {
            return
        }
        isInvalidated = true
        client.setQueuedWebRTCSignalPolicy(nil)
        
        runTask?.cancel()
        runTask = nil
        pendingDrainTask?.cancel()
        pendingDrainTask = nil
        voipTokenSyncTask?.cancel()
        voipTokenSyncTask = nil
        
        for pending in pendingOffers.values {
            pending.task.cancel()
        }
        pendingOffers.removeAll()
        
        for signalTask in signalTasks.values {
            signalTask.task.cancel()
        }
        signalTasks.removeAll()
        
        callHost.detach(service: self)
        membersManager.invalidate()
        callHost.webRTCLogger.setEnabled(false, directory: client.webRTCLogURL)
        
        let allEntries = Array(entries.values)
        entries.removeAll()
        activeCallID = nil
        
        await client.managedTaskQueue.cancel(key: SyncVoIPTokenTask.taskKey)
        
        for entry in allEntries {
            entry.call.onEvent = nil
            await entry.call.end(
                reason: .ended,
                by: .remote,
                sendSignal: false,
                recordHistory: false,
            ).value
            callHost.reportCallEnded(id: entry.id, reason: .ended, side: .remote)
            await releaseMessaging(id: entry.id, keepAlive: entry.keepAlive)
        }
        callHost.deactivateAudioIfIdle()
        presenter?.dismissCallingInterface()
    }
    
    func registerForPushKitNotificationsIfAvailable() {
        guard !isInvalidated else {
            return
        }
        callHost.registerPushKitIfAvailable()
    }
    
    func handleCallNotificationTap() {
        guard !isInvalidated else {
            return
        }
        schedulePendingSignalDrain()
    }
    
    func setWebRTCLogEnabled(_ enabled: Bool) {
        callHost.webRTCLogger.setEnabled(enabled, directory: client.webRTCLogURL)
    }
    
    func setAudioOutput(_ output: CallAudioOutput) {
        guard !isInvalidated else {
            return
        }
        callHost.audioController.setAudioOutput(output)
    }
    
}

// MARK: - User Actions
extension CallService {
    
    func makePeerCall(with remoteUser: UserItem) async {
        guard !isInvalidated else {
            return
        }
        let uuid = UUID()
        let call = OutgoingPeerCall(
            uuid: uuid,
            client: client,
            remoteUser: remoteUser,
        )
        let metadata = CallDisplayMetadata(
            handleValue: remoteUser.userId,
            localizedName: remoteUser.fullName,
            isGroup: false,
        )
        await startOutgoingCall(
            call: call,
            key: .peer(uuid),
            metadata: metadata,
        )
    }
    
    func makeGroupCall(conversation: ConversationItem, invitees: [UserItem]) async {
        guard !isInvalidated else {
            return
        }
        client.logs.call.info(category: "CallService", message: "New group call from user action")
        let uuid = UUID()
        let call = GroupCall(
            uuid: uuid,
            client: client,
            membersManager: membersManager,
            conversation: conversation,
            currentUser: currentUserItem,
            isOutgoing: true,
            inviters: [],
            invitees: invitees,
        )
        let metadata = CallDisplayMetadata(
            handleValue: conversation.conversationId,
            localizedName: conversation.getConversationName(),
            isGroup: true,
        )
        await startOutgoingCall(
            call: call,
            key: .group(conversationID: conversation.conversationId),
            metadata: metadata,
        )
    }
    
    func requestAnswerCall(with uuid: UUID) async {
        guard entries[uuid] != nil else {
            presenter?.dismissCallingInterface()
            return
        }
        do {
            try await callHost.requestAnswerCall(id: uuid)
        } catch {
            presenter?.dismissCallingInterface()
            client.logs.call.error(category: "CallService", message: "Request answer call failed: \(error)")
        }
    }
    
    func requestSetMute(with uuid: UUID, muted: Bool) async throws(CallError) {
        guard entries[uuid] != nil else {
            throw .missingCall(uuid: uuid)
        }
        try await callHost.requestSetMuted(id: uuid, isMuted: muted)
    }
    
    func requestEndCall(with uuid: UUID) async {
        guard let entry = entries[uuid] else {
            presenter?.dismissCallingInterface()
            return
        }
        client.logs.call.info(category: "CallService", message: "Request end call: \(entry.id.uuidString.lowercased())")
        do {
            try await callHost.requestEndCall(id: uuid)
        } catch {
            presenter?.dismissCallingInterface()
            client.logs.call.error(category: "CallService", message: "Request end call failed: \(error)")
        }
    }
    
    private func startOutgoingCall(
        call: Call,
        key: CallKey,
        metadata: CallDisplayMetadata,
    ) async {
        guard !isStartingOutgoingCall, entries.isEmpty else {
            presenter?.alert(error: CallError.busy)
            return
        }
        isStartingOutgoingCall = true
        defer {
            isStartingOutgoingCall = false
        }
        guard await client.connectionState == .connected else {
            presenter?.alert(error: CallError.networkFailure)
            return
        }
        guard !isInvalidated, entries.isEmpty else {
            if !isInvalidated {
                presenter?.alert(error: CallError.busy)
            }
            return
        }
        
        let uuid = call.uuid
        guard await storeCall(call, key: key, keepAlive: nil, requireIdle: true) else {
            if !isInvalidated {
                presenter?.alert(error: CallError.busy)
            }
            return
        }
        client.logs.call.info(category: "CallService", message: "Call started with UUID: \(uuid)")
        
        do {
            try await callHost.requestStartCall(
                id: uuid,
                key: key,
                metadata: metadata,
            )
            if entries[uuid] != nil {
                activeCallID = uuid
            } else if isInvalidated {
                // Invalidated before the call was known by the system
                callHost.reportCallEnded(id: uuid, reason: .failed, side: .local)
            }
        } catch {
            client.logs.call.warning(category: "CallService", message: "System rejected start call: \(error)")
            let isAlreadyEnded = call.state == .disconnecting
            await call.end(
                reason: .failed,
                by: .local,
                sendSignal: false,
                recordHistory: false,
            ).value
            if !isAlreadyEnded {
                presenter?.alert(error: error)
            }
            finishCall(id: uuid, reason: .failed, side: .local)
        }
    }
    
}

// MARK: - CallHost Callbacks
extension CallService {
    
    /// Called by `CallHost` after resolving the signed-in session for an incoming VoIP push.
    /// Takes the ownership of `activeCallKeepAlive` only if the call is adopted. `CallHost` holds CallKit
    /// actions until this returns.
    func adoptIncomingVoIPCall(
        payload: VoIPPushPayload,
        activeCallKeepAlive: ProcessKeepAliveToken?,
    ) async -> VoIPAdoptionResult {
        guard !isInvalidated else {
            return .failed
        }
        let uuid = payload.callUUID
        switch payload {
        case .peer:
            handledCallIDs.insert(uuid)
            let messageExists = (try? await client.messages.messageExists(id: uuid.uuidString.lowercased())) ?? false
            guard !messageExists, !endedCallIDs.contains(uuid) else {
                client.logs.call.info(category: "CallService", message: "VoIP peer call \(uuid.uuidString.lowercased()) already handled; ending")
                return .alreadyHandled
            }
        case .group:
            break
        }
        guard let call = await makeIncomingCall(payload: payload) else {
            return .failed
        }
        
        guard await storeCall(call, key: payload.key, keepAlive: activeCallKeepAlive, requireIdle: false) else {
            return .failed
        }
        if case let .peer(peerUUID, _, _) = payload,
           let pending = pendingOffers.removeValue(forKey: peerUUID)
        {
            pending.task.cancel()
            enqueueSignalTask(for: payload.key) { [weak self] in
                guard let self, !self.isInvalidated else {
                    return
                }
                await self.handlePeerOffer(signal: pending.signal, uuid: peerUUID)
                for candidate in pending.candidates {
                    self.handlePeerCandidate(callUUID: peerUUID, signal: candidate)
                }
            }
        }
        if call.state == .incoming {
            call.scheduleUnansweredTimer()
        }
        let localizedName = call.localizedName
        callHost.updateCall(id: uuid, localizedName: localizedName)
        schedulePendingSignalDrain()
        client.logs.call.info(category: "CallService", message: "Adopted VoIP call from: \(localizedName), uuid: \(uuid.uuidString.lowercased())")
        return .adopted
    }
    
    /// Called by `CallHost` when CallKit blocks a VoIP push (e.g., Do Not Disturb or block list).
    /// Sends the decline signal and persists local call history so the remote caller stops ringing.
    func handleBlockedVoIPCall(
        payload: VoIPPushPayload,
        error: CallError,
    ) async {
        guard !isInvalidated else {
            return
        }
        let uuid = payload.callUUID
        await client.beginCallMessaging(id: uuid)
        let messageExists: Bool
        switch payload {
        case .peer:
            handledCallIDs.insert(uuid)
            endedCallIDs.insert(uuid)
            messageExists = (try? await client.messages.messageExists(id: uuid.uuidString.lowercased())) ?? false
        case .group:
            messageExists = false
        }
        if !messageExists, let call = await makeIncomingCall(payload: payload) {
            await call.end(
                reason: Call.EndedReason(error: error),
                by: .local,
                sendSignal: true,
                recordHistory: true,
            ).value
        }
        await client.endCallMessaging(id: uuid)
    }
    
    func performStartCall(id: UUID) async -> Bool {
        guard !isInvalidated, let entry = entries[id] else {
            client.logs.call.error(category: "CallService", message: "Missing call \(id) in performStart")
            return false
        }
        activeCallID = id
        presenter?.showCallingInterface(call: entry.call, animated: true)
        if entry.call is OutgoingPeerCall {
            callHost.updateCall(id: id, localizedName: entry.call.localizedName)
        }
        return await connect(entry.call)
    }
    
    func performAnswerCall(id: UUID) async -> Bool {
        guard !isInvalidated, let entry = entries[id] else {
            client.logs.call.error(category: "CallService", message: "Missing call \(id) in performAnswer")
            return false
        }
        guard entry.call.state == .incoming else {
            client.logs.call.warning(category: "CallService", message: "Call \(id) is not waiting for an answer")
            return false
        }
        activeCallID = id
        presenter?.showCallingInterface(call: entry.call, animated: true)
        return await connect(entry.call)
    }
    
    func performEndCall(id: UUID) async -> Bool {
        guard !isInvalidated, let entry = entries[id] else {
            client.logs.call.error(category: "CallService", message: "Missing call \(id) in performEnd")
            return false
        }
        let reason: Call.EndedReason = switch entry.call.state {
        case .incoming:
            .declined
        case .outgoing:
            .cancelled
        default:
            .ended
        }
        await entry.call.end(
            reason: reason,
            by: .local,
            sendSignal: true,
            recordHistory: true,
        ).value
        return true
    }
    
    func performSetMuted(id: UUID, isMuted: Bool) -> Bool {
        guard !isInvalidated, let entry = entries[id] else {
            return false
        }
        entry.call.isMuted = isMuted
        return true
    }
    
    func handleVoIPTokenChanged(_ state: VoIPTokenState) {
        guard !isInvalidated else {
            return
        }
        syncVoIPTokenIfNeeded(state)
    }
    
    func handleAudioSessionActivated() {
        guard !isInvalidated else {
            return
        }
        if let activeID = activeCallID,
           let peerCall = entries[activeID]?.call as? PeerCall,
           peerCall.state == .outgoing
        {
            callHost.audioController.playOutgoingRingtone()
        }
    }
    
    func handleAudioOutputChanged() {
        guard !isInvalidated else {
            return
        }
        presenter?.didChangeAudioOutput()
    }
    
    func handleSystemReset() {
        guard !isInvalidated else {
            return
        }
        client.logs.call.warning(category: "CallService", message: "Handling CallKit provider reset")
        let allCalls = entries.values.map(\.call)
        for call in allCalls {
            call.fail()
        }
    }
    
    /// Returns `nil` if it's a group call whose conversation is missing or quit.
    private func makeIncomingCall(payload: VoIPPushPayload) async -> Call? {
        switch payload {
        case let .peer(uuid, userID, fullName):
            if let user = try? await client.users.fetchItem(id: userID) {
                return IncomingPeerCall(uuid: uuid, client: client, remoteUser: user)
            } else {
                return IncomingPeerCall(
                    uuid: uuid,
                    client: client,
                    remoteUserID: userID,
                    remoteUsername: fullName,
                )
            }
        case let .group(uuid, conversationID, inviterID, _):
            guard let conversation = try? await client.conversations.fetchItem(id: conversationID),
                  conversation.status != ConversationStatus.quit.rawValue
            else {
                client.logs.call.info(category: "CallService", message: "VoIP group call conversation missing or quit: \(conversationID)")
                return nil
            }
            let inviters: [UserItem] = if let inviter = try? await client.users.fetchItem(id: inviterID) {
                [inviter]
            } else {
                []
            }
            return GroupCall(
                uuid: uuid,
                client: client,
                membersManager: membersManager,
                conversation: conversation,
                currentUser: currentUserItem,
                isOutgoing: false,
                inviters: inviters,
                invitees: [],
            )
        }
    }
    
    private func connect(_ call: Call) async -> Bool {
        do {
            try await call.connect()
            return true
        } catch {
            call.log(.error, "Failed to start connecting: \(error)")
            if call.isOutgoing && call.state != .disconnecting {
                presenter?.alert(error: error)
            }
            // Does nothing if it's failed because of the call has been ended
            await call.fail().value
            return false
        }
    }
    
}

// MARK: - Client & Call Event Handlers
extension CallService {
    
    private func handleAccountUpdate(_ account: Account) {
        guard !isInvalidated else {
            return
        }
        currentUserItem = UserItem.createUser(
            userId: account.userID,
            fullName: account.fullName,
            identityNumber: account.identityNumber,
            avatarUrl: account.avatarURL,
            appId: nil,
            membership: account.userMembership,
        )
    }
    
    private func handleMessagingEvent(_ event: MessagingEvent) {
        guard !isInvalidated else {
            return
        }
        switch event {
        case let .callSignalReceived(signal):
            enqueueIncomingSignal(signal)
        case let .senderKeyChanged(conversationID, userID, sessionID):
            if let call = groupCall(for: conversationID) {
                call.handleSenderKeyChanged(userID: userID, sessionID: sessionID)
            }
        case let .groupParticipantsChanged(conversationID):
            membersManager.handleParticipantsChanged(conversationID: conversationID)
        default:
            break
        }
    }
    
    private func handleLifecycleEvent(_ event: MixinClient.LifecycleEvent) async {
        guard !isInvalidated else {
            return
        }
        switch event {
        case .didResumeAccess:
            schedulePendingSignalDrain()
        case .clockSkewDetected:
            for pending in pendingOffers.values {
                pending.task.cancel()
            }
            pendingOffers.removeAll()
            let activeCalls = Array(entries.values.map(\.call))
            for call in activeCalls {
                await call.end(
                    reason: .failed,
                    by: .local,
                    sendSignal: false,
                    recordHistory: true,
                ).value
            }
        case .invalidated:
            await invalidate()
        }
    }
    
    private func handleCallEvent(id: UUID, event: Call.Event) {
        guard !isInvalidated, let entry = entries[id] else {
            return
        }
        // The ringtone may belong to another call
        let isRingtoneOwner = id == activeCallID || entries.count == 1
        switch event {
        case let .stateChanged(oldState, newState):
            switch newState {
            case .incoming, .outgoing, .restarting:
                break
            case .connecting:
                if isRingtoneOwner {
                    callHost.audioController.stopRingtone()
                }
                if entry.call is OutgoingPeerCall {
                    callHost.reportOutgoingConnecting(id: id)
                }
            case .connected:
                if oldState == .connecting {
                    callHost.audioController.vibrateOnce()
                }
                if entry.call is OutgoingPeerCall {
                    callHost.reportOutgoingConnected(id: id)
                }
            case .disconnecting:
                if isRingtoneOwner {
                    callHost.audioController.stopRingtone()
                }
            }
            
        case let .localizedNameUpdated(name):
            callHost.updateCall(id: id, localizedName: name)
            
        case let .ended(reason, side):
            finishCall(id: id, reason: reason, side: side)
        }
    }
    
    private func schedulePendingSignalDrain() {
        pendingDrainTask?.cancel()
        let client = self.client
        pendingDrainTask = Task {
            do {
                _ = try await client.drainPendingCallSignals(
                    callTimeout: Call.timeoutInterval,
                    now: Date(),
                )
            } catch {
                if !MixinClientError.isLifecycleInterruption(error),
                   (error as? MixinClientError) != .migrationRequiredInMainApp
                {
                    client.logs.call.error(category: "CallService", message: "Failed to drain pending call signals: \(error)")
                }
            }
        }
    }
    
    private func syncVoIPTokenIfNeeded(_ state: VoIPTokenState) {
        let tokenValue: String
        let isRemoval: Bool
        switch state {
        case .unknown:
            return
        case let .token(token):
            tokenValue = token
            isRemoval = false
        case .remove:
            tokenValue = Self.voipTokenRemoveValue
            isRemoval = true
        }
        voipTokenSyncTask?.cancel()
        let client = self.client
        voipTokenSyncTask = Task { [weak self] in
            await client.managedTaskQueue.cancel(key: SyncVoIPTokenTask.taskKey)
            guard let self, !Task.isCancelled, !self.isInvalidated else {
                return
            }
            let task = SyncVoIPTokenTask(
                client: client,
                tokenValue: tokenValue,
                isRemoval: isRemoval,
            )
            await client.managedTaskQueue.enqueue(task)
        }
    }
    
}

// MARK: - Incoming Signal Routing
extension CallService {
    
    private func enqueueIncomingSignal(_ signal: IncomingCallSignal) {
        let key: CallKey
        switch signal.category {
        case .krakenInvite, .krakenPublish, .krakenEnd, .krakenCancel, .krakenDecline:
            key = .group(conversationID: signal.conversationID)
        default:
            // Signals refer to the call with `quoteMessageID`, except the first offer whose `messageID` is the call
            let isNewOffer = signal.category == .webRTCAudioOffer && signal.quoteMessageID.isEmpty
            guard let uuid = UUID(uuidString: isNewOffer ? signal.messageID : signal.quoteMessageID) else {
                client.logs.call.error(category: "CallService", message: "\(signal.category) with invalid UUID: \(signal.messageID), quoting: \(signal.quoteMessageID)")
                return
            }
            if isNewOffer {
                handledCallIDs.insert(uuid)
            }
            key = .peer(uuid)
        }
        enqueueSignalTask(for: key) { [weak self] in
            await self?.handleIncomingSignal(signal, key: key)
        }
    }
    
    /// Runs operations of the same call one by one, in the order they are enqueued.
    private func enqueueSignalTask(
        for key: CallKey,
        operation: @escaping @MainActor () async -> Void,
    ) {
        let id = UUID()
        let previous = signalTasks[key]?.task
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard !Task.isCancelled else {
                return
            }
            await operation()
            self?.removeSignalTask(id: id, for: key)
        }
        signalTasks[key] = SignalTask(id: id, task: task)
    }
    
    private func removeSignalTask(id: UUID, for key: CallKey) {
        // A newer one may have been enqueued
        if signalTasks[key]?.id == id {
            signalTasks.removeValue(forKey: key)
        }
    }
    
    private func handleIncomingSignal(_ signal: IncomingCallSignal, key: CallKey) async {
        let adoptionResult = await callHost.waitForPendingAdoption(key: key)
        guard !isInvalidated, !Task.isCancelled else {
            return
        }
        let isEndedByPush = adoptionResult == .alreadyHandled || (adoptionResult == .adopted && entry(for: key) == nil)
        
        switch signal.category {
        case .webRTCAudioOffer:
            guard case let .peer(uuid) = key else {
                return
            }
            guard signal.quoteMessageID.isEmpty else {
                handlePeerRestartOffer(signal: signal, uuid: uuid)
                return
            }
            guard !isEndedByPush, !endedCallIDs.contains(uuid) else {
                client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Drop offer, call has ended")
                return
            }
            guard signal.isListPendingMessage && entries[uuid] == nil else {
                await handlePeerOffer(signal: signal, uuid: uuid)
                return
            }
            if signal.isTimedOut {
                client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Offer from LIST_PENDING is timed out")
                let draft = LocalCallHistoryDraft(
                    messageID: signal.messageID,
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: .webRTCAudioCancel,
                    mediaDuration: 0,
                    status: .delivered,
                    quoteMessageID: nil,
                    createdAt: signal.historyCreatedAt,
                    isDisappearing: false,
                )
                _ = try? await client.recordCallHistoryMessage(draft)
            } else {
                let existingCandidates = pendingOffers[uuid]?.candidates ?? []
                pendingOffers[uuid]?.task.cancel()
                let task = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(for: Self.listPendingMessageDelay)
                    } catch {
                        return
                    }
                    self?.enqueueSignalTask(for: key) { [weak self] in
                        await self?.flushPendingOffer(uuid: uuid, signal: signal)
                    }
                }
                pendingOffers[uuid] = PendingOfferEntry(
                    signal: signal,
                    task: task,
                    candidates: existingCandidates,
                )
                client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Offer from LIST_PENDING buffered")
            }
            
        case .webRTCAudioAnswer:
            await handlePeerAnswer(signal: signal)
            
        case .webRTCAudioCancel, .webRTCAudioDecline, .webRTCAudioBusy, .webRTCAudioFailed, .webRTCAudioEnd:
            guard case let .peer(uuid) = key else {
                return
            }
            let pending = pendingOffers.removeValue(forKey: uuid)
            pending?.task.cancel()
            if entries[uuid] != nil {
                await handlePeerEnd(uuid: uuid, category: signal.category, signal: signal)
            } else if pending != nil {
                let draft = LocalCallHistoryDraft(
                    messageID: signal.quoteMessageID,
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: signal.category,
                    mediaDuration: 0,
                    status: .delivered,
                    quoteMessageID: nil,
                    createdAt: signal.historyCreatedAt,
                    isDisappearing: false,
                )
                _ = try? await client.recordCallHistoryMessage(draft)
                client.logs.call.info(category: "CallService", message: "[\(signal.quoteMessageID)] Removed buffered offer due to: \(signal.category)")
            } else {
                await handlePeerEnd(uuid: uuid, category: signal.category, signal: signal)
            }
            
        case .webRTCICECandidate:
            guard case let .peer(uuid) = key else {
                return
            }
            if pendingOffers[uuid] != nil {
                pendingOffers[uuid]?.candidates.append(signal)
                client.logs.call.info(category: "CallService", message: "[\(signal.quoteMessageID)] Candidate buffered")
            } else {
                handlePeerCandidate(callUUID: uuid, signal: signal)
            }
            
        case .krakenPublish:
            handleKrakenPublish(signal: signal)
            
        case .krakenInvite:
            guard !isEndedByPush else {
                client.logs.call.info(category: "CallService", message: "[\(signal.conversationID)] Drop invitation, call has ended")
                return
            }
            // The notification extension may have received the invitation long before the app gets it
            if signal.isTimedOut && (signal.isListPendingMessage || signal.fromPendingHandoff) {
                let draft = LocalCallHistoryDraft.groupCall(
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: .krakenInvite,
                    createdAt: signal.historyCreatedAt,
                )
                _ = try? await client.recordCallHistoryMessage(draft)
                client.logs.call.info(category: "CallService", message: "[\(signal.conversationID)] Outdated invitation saved to db")
            } else {
                await handleGroupInvitation(signal: signal)
            }
            
        case .krakenEnd:
            handleKrakenEnd(signal: signal)
            
        case .krakenCancel:
            handleKrakenCancel(signal: signal)
            
        case .krakenDecline:
            handleKrakenDecline(signal: signal)
            
        default:
            client.logs.call.error(category: "CallService", message: "Unhandled category: \(signal.category)")
        }
    }
    
    private func flushPendingOffer(uuid: UUID, signal: IncomingCallSignal) async {
        guard !isInvalidated, let pending = pendingOffers.removeValue(forKey: uuid) else {
            return
        }
        client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Waking buffered offer with \(pending.candidates.count) candidates")
        await handlePeerOffer(signal: signal, uuid: uuid)
        for candidate in pending.candidates {
            handlePeerCandidate(callUUID: uuid, signal: candidate)
        }
    }
    
}

// MARK: - Peer Call Handlers
extension CallService {
    
    private func handlePeerRestartOffer(signal: IncomingCallSignal, uuid: UUID) {
        guard let sdpString = signal.decodedContent,
              let sdp = RTCSessionDescription(jsonString: sdpString)
        else {
            client.logs.call.error(category: "CallService", message: "Restart offer with invalid content: \(signal.blazeData.dataBase64)")
            return
        }
        guard activeCallID == uuid, let call = entries[uuid]?.call as? IncomingPeerCall else {
            client.logs.call.info(category: "CallService", message: "No corresponding call with: \(signal.quoteMessageID), drop restart offer")
            return
        }
        client.logs.call.info(category: "CallService", message: "Got restart offer for: \(uuid.uuidString.lowercased())")
        takeRemoteOffer(sdp, call: call, isRestart: true)
    }
    
    private func handlePeerOffer(signal: IncomingCallSignal, uuid: UUID) async {
        guard !isInvalidated, !endedCallIDs.contains(uuid) else {
            return
        }
        guard let user = try? await client.users.fetchItem(id: signal.userID) else {
            client.logs.call.error(category: "CallService", message: "Offer with non-existent user id: \(signal.userID)")
            return
        }
        guard !isInvalidated else {
            return
        }
        guard let sdpString = signal.decodedContent,
              let sdp = RTCSessionDescription(jsonString: sdpString)
        else {
            client.logs.call.error(category: "CallService", message: "Offer with invalid content: \(signal.blazeData.dataBase64)")
            return
        }
        
        let metadata = CallDisplayMetadata(
            handleValue: user.userId,
            localizedName: user.fullName,
            isGroup: false,
        )
        let claim = await callHost.claimIncomingCall(
            key: .peer(uuid),
            metadata: metadata,
        )
        switch claim {
        case .alreadyHandled:
            client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Drop offer, call has been handled via push")
            
        case let .alreadyAdopted(existingUUID):
            guard let existing = entries[existingUUID]?.call as? IncomingPeerCall else {
                client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Drop offer, adopted call already ended")
                return
            }
            client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Got offer of an adopted call from: \(user.fullName)")
            existing.remoteUser = user
            takeRemoteOffer(sdp, call: existing, isRestart: false)
            
        case let .reserved(reservedUUID):
            let call = IncomingPeerCall(uuid: reservedUUID, client: client, remoteUser: user)
            guard await storeCall(call, key: .peer(reservedUUID), keepAlive: nil, requireIdle: false) else {
                callHost.reportCallEnded(id: reservedUUID, reason: .failed, side: .local)
                return
            }
            client.logs.call.info(category: "CallService", message: "New incoming peer call from: \(user.fullName), uuid: \(reservedUUID.uuidString.lowercased())")
            takeRemoteOffer(sdp, call: call, isRestart: false)
            // It may wait for the user to grant microphone permission. Don't block signals of this call.
            Task {
                await self.reportIncomingCall(call, metadata: metadata)
            }
        }
    }
    
    /// Doesn't wait for the connection if the call has been answered.
    private func takeRemoteOffer(
        _ sdp: RTCSessionDescription,
        call: IncomingPeerCall,
        isRestart: Bool,
    ) {
        do {
            try call.takeRemoteSDP(sdp, isRestart: isRestart)
        } catch {
            call.log(.error, "Failed to take remote SDP from offer: \(error)")
            call.fail()
        }
    }
    
    private func handlePeerAnswer(signal: IncomingCallSignal) async {
        guard let uuid = UUID(uuidString: signal.quoteMessageID) else {
            client.logs.call.error(category: "CallService", message: "Answer with invalid UUID: \(signal.messageID)")
            return
        }
        guard let sdpString = signal.decodedContent,
              let sdp = RTCSessionDescription(jsonString: sdpString)
        else {
            client.logs.call.error(category: "CallService", message: "Answer with invalid content: \(signal.blazeData.dataBase64)")
            return
        }
        guard let call = entries[uuid]?.call as? OutgoingPeerCall else {
            client.logs.call.info(category: "CallService", message: "Got answer without corresponding call: \(signal.quoteMessageID)")
            return
        }
        do {
            try await call.takeRemoteAnswer(sdp: sdp)
        } catch {
            call.log(.error, "Failed to take remote SDP from answer: \(error)")
            call.fail()
        }
    }
    
    private func handlePeerEnd(uuid: UUID, category: MessageCategory, signal: IncomingCallSignal) async {
        let reason: Call.EndedReason
        switch category {
        case .webRTCAudioCancel:
            reason = .cancelled
        case .webRTCAudioDecline:
            reason = .declined
        case .webRTCAudioBusy:
            reason = .busy
        case .webRTCAudioFailed:
            reason = .failed
        case .webRTCAudioEnd:
            reason = .ended
        default:
            client.logs.call.info(category: "CallService", message: "Invalid end call category: \(category)")
            return
        }
        guard let call = entries[uuid]?.call as? PeerCall else {
            client.logs.call.info(category: "CallService", message: "Got \(category) without corresponding call: \(signal.quoteMessageID)")
            return
        }
        await call.end(
            reason: reason,
            by: .remote,
            sendSignal: false,
            recordHistory: true,
        ).value
    }
    
    private func handlePeerCandidate(callUUID: UUID, signal: IncomingCallSignal) {
        guard let candidatesString = signal.decodedContent else {
            client.logs.call.error(category: "CallService", message: "Candidate with invalid content: \(signal.blazeData.dataBase64)")
            return
        }
        let newCandidates = [RTCIceCandidate](jsonString: candidatesString)
        guard !newCandidates.isEmpty else {
            client.logs.call.error(category: "CallService", message: "Got empty candidates for: \(callUUID)")
            return
        }
        guard let call = entries[callUUID]?.call as? PeerCall else {
            client.logs.call.info(category: "CallService", message: "Got candidate without corresponding call: \(signal.quoteMessageID)")
            return
        }
        call.addRemoteCandidates(newCandidates)
    }
    
}

// MARK: - Group Call Handlers
extension CallService {
    
    private func handleKrakenPublish(signal: IncomingCallSignal) {
        client.logs.call.info(category: "CallService", message: "Got publish from: \(signal.userID), conversation: \(signal.conversationID)")
        let userID = signal.userID
        let conversationID = signal.conversationID
        let call = groupCall(for: conversationID)
        membersManager.addMember(with: userID, toConversationWith: conversationID)
        call?.subscribe(to: .user(userID))
    }
    
    private func handleGroupInvitation(signal: IncomingCallSignal) async {
        guard !isInvalidated else {
            return
        }
        if let existing = groupCall(for: signal.conversationID) {
            if existing.state == .incoming {
                existing.appendInviter(with: signal.userID)
            }
            return
        }
        guard let conversation = try? await client.conversations.fetchItem(id: signal.conversationID) else {
            client.logs.call.error(category: "CallService", message: "No conversation: \(signal.conversationID)")
            return
        }
        let inviters: [UserItem] = if let user = try? await client.users.fetchItem(id: signal.userID) {
            [user]
        } else {
            []
        }
        let metadata = CallDisplayMetadata(
            handleValue: conversation.conversationId,
            localizedName: conversation.getConversationName(),
            isGroup: true,
        )
        let claim = await callHost.claimIncomingCall(
            key: .group(conversationID: signal.conversationID),
            metadata: metadata,
        )
        switch claim {
        case .alreadyHandled:
            client.logs.call.info(category: "CallService", message: "[\(signal.conversationID)] Drop invitation, call has been handled via push")
            
        case let .alreadyAdopted(existingUUID):
            if let existing = entries[existingUUID]?.call as? GroupCall,
               existing.state == .incoming
            {
                existing.appendInviter(with: signal.userID)
            }
            
        case let .reserved(reservedUUID):
            client.logs.call.info(category: "CallService", message: "New group call from WebSocket")
            let call = GroupCall(
                uuid: reservedUUID,
                client: client,
                membersManager: membersManager,
                conversation: conversation,
                currentUser: currentUserItem,
                isOutgoing: false,
                inviters: inviters,
                invitees: [],
            )
            guard await storeCall(call, key: .group(conversationID: signal.conversationID), keepAlive: nil, requireIdle: false) else {
                callHost.reportCallEnded(id: reservedUUID, reason: .failed, side: .local)
                return
            }
            let reportMetadata = CallDisplayMetadata(
                handleValue: conversation.conversationId,
                localizedName: call.localizedName,
                isGroup: true,
            )
            // It may wait for the user to grant microphone permission. Don't block signals of this call.
            Task {
                guard await self.reportIncomingCall(call, metadata: reportMetadata) == .ringing else {
                    return
                }
                if call.state == .incoming {
                    call.scheduleUnansweredTimer()
                }
                let draft = LocalCallHistoryDraft.groupCall(
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: .krakenInvite,
                    createdAt: signal.createdAt,
                )
                _ = try? await client.recordCallHistoryMessage(draft)
            }
        }
    }
    
    private func handleKrakenEnd(signal: IncomingCallSignal) {
        client.logs.call.info(category: "CallService", message: "KRAKEN_END from \(signal.userID)")
        let userID = signal.userID
        let conversationID = signal.conversationID
        let call = groupCall(for: conversationID)
        membersManager.removeMember(with: userID, fromConversationWith: conversationID)
        call?.reportEnd(fromUserWith: userID)
    }
    
    private func handleKrakenCancel(signal: IncomingCallSignal) {
        client.logs.call.info(category: "CallService", message: "KRAKEN_CANCEL from \(signal.userID)")
        let call = groupCall(for: signal.conversationID)
        call?.reportCancel(fromUserWith: signal.userID, createdAt: signal.createdAt)
    }
    
    private func handleKrakenDecline(signal: IncomingCallSignal) {
        client.logs.call.info(category: "CallService", message: "KRAKEN_DECLINE from \(signal.userID)")
        let userID = signal.userID
        let conversationID = signal.conversationID
        let call = groupCall(for: conversationID)
        membersManager.removeMember(with: userID, fromConversationWith: conversationID)
        call?.reportDecline(fromUserWith: userID, createdAt: signal.createdAt)
    }
    
}

// MARK: - Internal Entry Helpers
extension CallService {
    
    /// Every call must be stored with this function before it's reported to the system.
    /// - Returns: `false` if this service is invalidated, or there is already a call with the same key.
    ///   `call` is ended without any signal in this case.
    private func storeCall(
        _ call: Call,
        key: CallKey,
        keepAlive: ProcessKeepAliveToken?,
        requireIdle: Bool,
    ) async -> Bool {
        let id = call.uuid
        let keepAlive = keepAlive ?? callHost.acquireCallKeepAlive(id: id)
        await client.beginCallMessaging(id: id)
        guard !isInvalidated, entry(for: key) == nil, !requireIdle || entries.isEmpty else {
            client.logs.call.warning(category: "CallService", message: "Drop call: \(id), is invalidated: \(isInvalidated)")
            await call.end(
                reason: .failed,
                by: .local,
                sendSignal: false,
                recordHistory: false,
            ).value
            await releaseMessaging(id: id, keepAlive: keepAlive)
            return false
        }
        call.onEvent = { [weak self] event in
            self?.handleCallEvent(id: id, event: event)
        }
        entries[id] = CallEntry(
            id: id,
            key: key,
            call: call,
            keepAlive: keepAlive,
        )
        return true
    }
    
    @discardableResult
    private func reportIncomingCall(_ call: Call, metadata: CallDisplayMetadata) async -> IncomingCallReportResult {
        do {
            let presentation = try await callHost.reportIncomingCall(id: call.uuid, metadata: metadata)
            if presentation == .inAppUI, entries[call.uuid] != nil {
                presenter?.showCallingInterface(call: call, animated: true)
            }
            return .ringing
        } catch {
            client.logs.call.info(category: "CallService", message: "Incoming call blocked: \(error)")
            switch error {
            case .microphonePermissionDenied:
                presenter?.handleMicrophoneDeniedOnIncomingCall()
            default:
                break
            }
            await call.end(
                reason: Call.EndedReason(error: error),
                by: .local,
                sendSignal: true,
                recordHistory: true,
            ).value
            return .blocked
        }
    }
    
    private func finishCall(
        id: UUID,
        reason: Call.EndedReason,
        side: Call.EndedSide,
    ) {
        guard let entry = entries.removeValue(forKey: id) else {
            return
        }
        entry.call.onEvent = nil
        endedCallIDs.insert(id)
        if activeCallID == id {
            activeCallID = nil
        }
        // Transition to a background-task-backed keep-alive BEFORE ending CallKit / deactivating audio,
        // so iOS cannot suspend the process with ProcessExclusiveLock held while end signals drain.
        let teardownKeepAlive = callHost.acquireCallTeardownKeepAlive(id: id)
        entry.keepAlive?.release()
        callHost.reportCallEnded(id: id, reason: reason, side: side)
        if entries.isEmpty {
            presenter?.dismissCallingInterface()
            callHost.deactivateAudioIfIdle()
        }
        // It takes seconds to stop messaging in background. Release after the system knows the call is ended.
        Task {
            await self.releaseMessaging(id: id, keepAlive: teardownKeepAlive)
        }
    }
    
    private func entry(for key: CallKey) -> CallEntry? {
        entries.values.first { $0.key == key }
    }
    
    private func groupCall(for conversationID: String) -> GroupCall? {
        entry(for: .group(conversationID: conversationID))?.call as? GroupCall
    }
    
    private func releaseMessaging(id: UUID, keepAlive: ProcessKeepAliveToken?) async {
        await client.endCallMessaging(id: id)
        keepAlive?.release()
    }
    
}

// MARK: - IncomingCallSignal
extension IncomingCallSignal {
    
    fileprivate var isListPendingMessage: Bool {
        source == BlazeMessage.Action.listPendingMessages.rawValue
    }
    
    fileprivate var isTimedOut: Bool {
        guard let date = Date(rfc3339: createdAt) else {
            return true
        }
        return -date.timeIntervalSinceNow >= Call.timeoutInterval
    }
    
    fileprivate var historyCreatedAt: String {
        Date(rfc3339: createdAt) == nil ? Date().rfc3339String() : createdAt
    }
    
}
