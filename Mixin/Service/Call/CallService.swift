import Foundation
import os
import WebRTC
import MixinClient

enum CallUIEvent: Sendable {
    case activeCallChanged(Call?)
    case presentCallInterface(Call, animated: Bool)
    case dismissCallInterface
    case audioOutputChanged(CallAudioOutput)
    case presentError(any Error)
    case microphoneDeniedOnIncomingCall
}

actor CallService {
    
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
    
    private struct CallRuntimeLease {
        
        let id: UUID
        private var keepAlive: ProcessKeepAliveToken?
        private var hasBegunMessaging: Bool
        
        init(
            id: UUID,
            keepAlive: ProcessKeepAliveToken?,
            hasBegunMessaging: Bool,
        ) {
            self.id = id
            self.keepAlive = keepAlive
            self.hasBegunMessaging = hasBegunMessaging
        }
        
        mutating func release(client: MixinClient) async {
            let token = keepAlive
            keepAlive = nil
            let shouldEndMessaging = hasBegunMessaging
            hasBegunMessaging = false
            if shouldEndMessaging {
                await client.endCallMessaging(id: id)
            }
            token?.release()
        }
        
    }
    
    private struct CallEntry {
        let id: UUID
        let key: CallKey
        let call: Call
        var lease: CallRuntimeLease
        let observationTask: Task<Void, Never>
    }
    
    private struct PendingOfferEntry {
        var task: Task<Void, Never>
        var candidates: [IncomingCallSignal]
    }
    
    private struct SignalTask {
        let id: UUID
        let task: Task<Void, Never>
    }
    
    private struct SnapshotLockState {
        var hasCall = false
        var activeCallUUID: UUID?
        var handledUUIDs: Set<UUID> = []
    }
    
    private static let listPendingMessageDelay: Duration = .seconds(2)
    private static let voipTokenRemoveValue = "REMOVE"
    
    nonisolated let client: MixinClient
    nonisolated let membersManager: GroupCallMembersManager
    
    nonisolated var hasCall: Bool {
        snapshotLock.withLock(\.hasCall)
    }
    
    nonisolated var activeCallUUID: UUID? {
        snapshotLock.withLock(\.activeCallUUID)
    }
    
    private let callSystem: any CallSystemInterface
    private let snapshotLock = OSAllocatedUnfairLock(initialState: SnapshotLockState())
    
    private var entries: [UUID: CallEntry] = [:]
    private var keyIndex: [CallKey: UUID] = [:]
    private var activeCallID: UUID? {
        didSet {
            guard activeCallID != oldValue else {
                return
            }
            syncSnapshotLock()
            let activeCall = activeCallID.flatMap { entries[$0]?.call }
            emitUIEvent(.activeCallChanged(activeCall))
        }
    }
    
    private var pendingOffers: [UUID: PendingOfferEntry] = [:]
    private var signalTasks: [CallKey: SignalTask] = [:]
    private var endedCallIDs: Set<UUID> = []
    private var uiEventContinuations: [UUID: AsyncStream<CallUIEvent>.Continuation] = [:]
    private var currentUserItem: UserItem?
    private var runTask: Task<Void, Never>?
    private var pendingDrainTask: Task<Void, Never>?
    private var isInvalidated = false
    
    @MainActor
    init(
        client: MixinClient,
        callSystem: any CallSystemInterface,
    ) {
        self.client = client
        self.callSystem = callSystem
        self.membersManager = GroupCallMembersManager(client: client)
        // Subscribe before returning, events emitted earlier than that are lost
        let messagingEvents = client.eventsSync()
        let system = callSystem.attach(service: self)
        Task {
            await self.start(
                messagingEvents: messagingEvents,
                systemEvents: system.events,
                voipTokenState: system.voipTokenState,
                audioOutput: system.audioOutput,
            )
        }
    }
    
    nonisolated func hasHandledCall(uuid: UUID) -> Bool {
        snapshotLock.withLock { $0.handledUUIDs.contains(uuid) }
    }
    
    func uiEvents() -> AsyncStream<CallUIEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            uiEventContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task {
                    await self?.removeUIEventContinuation(id: id)
                }
            }
        }
    }
    
    func invalidate() async {
        guard !isInvalidated else {
            return
        }
        isInvalidated = true
        
        runTask?.cancel()
        runTask = nil
        pendingDrainTask?.cancel()
        pendingDrainTask = nil
        
        for pending in pendingOffers.values {
            pending.task.cancel()
        }
        pendingOffers.removeAll()
        
        for signalTask in signalTasks.values {
            signalTask.task.cancel()
        }
        signalTasks.removeAll()
        
        await client.managedTaskQueue.cancel(key: SyncVoIPTokenTask.taskKey)
        await callSystem.detach(service: self)
        await membersManager.invalidate()
        await callSystem.setWebRTCLogEnabled(false, directory: client.webRTCLogURL)
        
        let allEntries = Array(entries.values)
        entries.removeAll()
        keyIndex.removeAll()
        activeCallID = nil
        syncSnapshotLock()
        
        for var entry in allEntries {
            entry.observationTask.cancel()
            await entry.call.end(
                reason: .ended,
                by: .remote,
                sendSignal: false,
                recordHistory: false,
            )
            await callSystem.reportCallEnded(id: entry.id, reason: .ended, side: .remote)
            await entry.lease.release(client: client)
        }
        await callSystem.deactivateAudioIfIdle()
        emitUIEvent(.dismissCallInterface)
        
        let continuations = uiEventContinuations
        uiEventContinuations.removeAll()
        for continuation in continuations.values {
            continuation.finish()
        }
    }
    
    func registerForPushKitNotificationsIfAvailable() async {
        guard !isInvalidated else {
            return
        }
        await callSystem.registerPushKitIfAvailable()
    }
    
    func handleCallNotificationTap() async {
        guard !isInvalidated else {
            return
        }
        schedulePendingSignalDrain()
    }
    
    func isWebRTCLogEnabled() async -> Bool {
        await callSystem.isWebRTCLogEnabled()
    }
    
    func setWebRTCLogEnabled(_ enabled: Bool) async {
        await callSystem.setWebRTCLogEnabled(enabled, directory: client.webRTCLogURL)
    }
    
    func setAudioOutput(_ output: CallAudioOutput) async {
        guard !isInvalidated else {
            return
        }
        await callSystem.setAudioOutput(output)
    }
    
}

// MARK: - User Actions
extension CallService {
    
    func makePeerCall(with remoteUser: UserItem) async {
        guard !isInvalidated else {
            return
        }
        let uuid = UUID()
        let call = await MainActor.run {
            OutgoingPeerCall(
                uuid: uuid,
                client: client,
                remoteUser: remoteUser,
            )
        }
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
        let currentUser = currentUserItem
        let call = await MainActor.run {
            GroupCall(
                uuid: uuid,
                client: client,
                membersManager: membersManager,
                conversation: conversation,
                currentUser: currentUser,
                isOutgoing: true,
                inviters: [],
                invitees: invitees,
            )
        }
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
            emitUIEvent(.dismissCallInterface)
            return
        }
        do {
            try await callSystem.requestAnswerCall(id: uuid)
        } catch {
            emitUIEvent(.dismissCallInterface)
            client.logs.call.error(category: "CallService", message: "Request answer call failed: \(error)")
        }
    }
    
    func requestSetMute(with uuid: UUID, muted: Bool) async throws(CallError) {
        guard entries[uuid] != nil else {
            throw .missingCall(uuid: uuid)
        }
        try await callSystem.requestSetMuted(id: uuid, isMuted: muted)
    }
    
    func requestEndCall(with uuid: UUID) async {
        guard let entry = entries[uuid] else {
            emitUIEvent(.dismissCallInterface)
            return
        }
        client.logs.call.info(category: "CallService", message: "Request end call: \(entry.id.uuidString.lowercased())")
        do {
            try await callSystem.requestEndCall(id: uuid)
        } catch {
            emitUIEvent(.dismissCallInterface)
            client.logs.call.error(category: "CallService", message: "Request end call failed: \(error)")
        }
    }
    
    private func startOutgoingCall(
        call: Call,
        key: CallKey,
        metadata: CallDisplayMetadata,
    ) async {
        guard await client.connectionState == .connected else {
            emitUIEvent(.presentError(CallError.networkFailure))
            return
        }
        guard entries.isEmpty else {
            emitUIEvent(.presentError(CallError.busy))
            return
        }
        
        let uuid = call.uuid
        guard await storeCall(call, key: key, keepAlive: nil) else {
            return
        }
        client.logs.call.info(category: "CallService", message: "Call started with UUID: \(uuid)")
        
        do {
            try await callSystem.requestStartCall(
                id: uuid,
                key: key,
                metadata: metadata,
            )
            if entries[uuid] != nil {
                activeCallID = uuid
            } else if isInvalidated {
                // Invalidated before the call was known by the system
                await callSystem.reportCallEnded(id: uuid, reason: .failed, side: .local)
            }
        } catch {
            client.logs.call.warning(category: "CallService", message: "System rejected start call: \(error)")
            let isAlreadyEnded = await MainActor.run { call.state == .disconnecting }
            await call.end(
                reason: .failed,
                by: .local,
                sendSignal: false,
                recordHistory: false,
            )
            if !isAlreadyEnded {
                emitUIEvent(.presentError(error))
            }
            await finishCall(id: uuid, reason: .failed, side: .local)
        }
    }
    
}

// MARK: - VoIP Push Adoption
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
        let call: Call
        switch payload {
        case let .peer(peerUUID, userID, fullName):
            markCallUUIDHandled(peerUUID)
            let messageExists = (try? await client.messages.messageExists(id: peerUUID.uuidString.lowercased())) ?? false
            guard !messageExists, !endedCallIDs.contains(peerUUID) else {
                client.logs.call.info(category: "CallService", message: "VoIP peer call \(peerUUID.uuidString.lowercased()) already handled; ending")
                return .alreadyHandled
            }
            let user = try? await client.users.fetchItem(id: userID)
            call = await MainActor.run {
                if let user {
                    IncomingPeerCall(uuid: peerUUID, client: client, remoteUser: user)
                } else {
                    IncomingPeerCall(
                        uuid: peerUUID,
                        client: client,
                        remoteUserID: userID,
                        remoteUsername: fullName,
                    )
                }
            }
            
        case let .group(groupUUID, conversationID, inviterID, _):
            guard let conversation = try? await client.conversations.fetchItem(id: conversationID),
                  conversation.status != ConversationStatus.quit.rawValue
            else {
                client.logs.call.info(category: "CallService", message: "VoIP group call conversation missing or quit: \(conversationID)")
                return .failed
            }
            let inviters: [UserItem] = if let inviter = try? await client.users.fetchItem(id: inviterID) {
                [inviter]
            } else {
                []
            }
            let currentUser = currentUserItem
            call = await MainActor.run {
                GroupCall(
                    uuid: groupUUID,
                    client: client,
                    membersManager: membersManager,
                    conversation: conversation,
                    currentUser: currentUser,
                    isOutgoing: false,
                    inviters: inviters,
                    invitees: [],
                )
            }
        }
        
        guard await storeCall(call, key: payload.key, keepAlive: activeCallKeepAlive) else {
            return .failed
        }
        let localizedName = await MainActor.run {
            if call.state == .incoming {
                call.scheduleUnansweredTimer()
            }
            return call.localizedName
        }
        await callSystem.updateCall(id: uuid, localizedName: localizedName)
        schedulePendingSignalDrain()
        client.logs.call.info(category: "CallService", message: "Adopted VoIP call from: \(localizedName), uuid: \(uuid.uuidString.lowercased())")
        return .adopted
    }
    
}

// MARK: - Structured Lifecycle & Event Loops
extension CallService {
    
    private func start(
        messagingEvents: AsyncStream<MessagingEvent>,
        systemEvents: AsyncStream<CallSystemEvent>,
        voipTokenState: VoIPTokenState,
        audioOutput: CallAudioOutput,
    ) async {
        guard !isInvalidated, runTask == nil else {
            return
        }
        runTask = Task { [weak self, client] in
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
                group.addTask {
                    for await event in systemEvents {
                        guard !Task.isCancelled else {
                            return
                        }
                        await self?.handleSystemEvent(event)
                    }
                }
            }
        }
        
        emitUIEvent(.audioOutputChanged(audioOutput))
        await syncVoIPTokenIfNeeded(voipTokenState)
        await client.setQueuedWebRTCSignalPolicy { [weak self] category in
            switch category {
            case .webRTCAudioOffer, .webRTCAudioAnswer, .webRTCICECandidate:
                self?.hasCall ?? false
            default:
                true
            }
        }
        guard !isInvalidated else {
            return
        }
        schedulePendingSignalDrain()
    }
    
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
    
    private func handleMessagingEvent(_ event: MessagingEvent) async {
        guard !isInvalidated else {
            return
        }
        switch event {
        case let .callSignalReceived(signal):
            enqueueIncomingSignal(signal)
        case let .senderKeyChanged(conversationID, userID, sessionID):
            if let call = groupCall(for: conversationID) {
                await MainActor.run {
                    call.handleSenderKeyChanged(userID: userID, sessionID: sessionID)
                }
            }
        case let .groupParticipantsChanged(conversationID):
            await MainActor.run {
                membersManager.handleParticipantsChanged(conversationID: conversationID)
            }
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
                )
            }
        case .invalidated:
            await invalidate()
        }
    }
    
    /// Events are handled one by one. Never wait for a connection or a network request here, otherwise
    /// the user is not able to end the call until it's finished.
    private func handleSystemEvent(_ event: CallSystemEvent) async {
        guard !isInvalidated else {
            return
        }
        switch event {
        case let .voipTokenChanged(state):
            await syncVoIPTokenIfNeeded(state)
            
        case let .performStart(id, responder):
            guard let entry = entries[id] else {
                client.logs.call.error(category: "CallService", message: "Missing call \(id) in performStart")
                responder.fail()
                return
            }
            activeCallID = id
            emitUIEvent(.presentCallInterface(entry.call, animated: true))
            if entry.call is OutgoingPeerCall {
                let localizedName = await MainActor.run { entry.call.localizedName }
                await callSystem.updateCall(id: id, localizedName: localizedName)
            }
            let completion = makeConnectionCompletion(call: entry.call, responder: responder)
            await MainActor.run {
                if let peerCall = entry.call as? OutgoingPeerCall {
                    peerCall.sendOffer(completion: completion)
                } else if let groupCall = entry.call as? GroupCall {
                    groupCall.connect(isRestarting: false, completion: completion)
                } else {
                    responder.fail()
                }
            }
            
        case let .performAnswer(id, responder):
            guard let entry = entries[id] else {
                client.logs.call.error(category: "CallService", message: "Missing call \(id) in performAnswer")
                responder.fail()
                return
            }
            guard await MainActor.run(body: { entry.call.state == .incoming }) else {
                client.logs.call.warning(category: "CallService", message: "Call \(id) is not waiting for an answer")
                responder.fail()
                return
            }
            activeCallID = id
            emitUIEvent(.presentCallInterface(entry.call, animated: true))
            let completion = makeConnectionCompletion(call: entry.call, responder: responder)
            await MainActor.run {
                if let peerCall = entry.call as? IncomingPeerCall {
                    peerCall.requestAnswer(completion: completion)
                } else if let groupCall = entry.call as? GroupCall {
                    groupCall.connect(isRestarting: false, completion: completion)
                } else {
                    responder.fail()
                }
            }
            
        case let .performEnd(id, responder):
            guard let entry = entries[id] else {
                client.logs.call.error(category: "CallService", message: "Missing call \(id) in performEnd")
                responder.fail()
                return
            }
            await MainActor.run {
                let reason: Call.EndedReason = switch entry.call.state {
                case .incoming:
                    .declined
                case .outgoing:
                    .cancelled
                default:
                    .ended
                }
                entry.call.end(
                    reason: reason,
                    by: .local,
                    sendSignal: true,
                    recordHistory: true,
                ) {
                    responder.fulfill()
                }
            }
            
        case let .performSetMuted(id, isMuted, responder):
            guard let entry = entries[id] else {
                responder.fail()
                return
            }
            await MainActor.run {
                entry.call.isMuted = isMuted
            }
            responder.fulfill()
            
        case .audioSessionActivated:
            if let activeID = activeCallID, let peerCall = entries[activeID]?.call as? PeerCall {
                let isOutgoing = await MainActor.run { peerCall.state == .outgoing }
                if isOutgoing {
                    await callSystem.playOutgoingRingtone()
                }
            }
            
        case let .audioOutputChanged(output):
            emitUIEvent(.audioOutputChanged(output))
            
        case .systemReset:
            client.logs.call.warning(category: "CallService", message: "Handling CallKit provider reset")
            let allCalls = entries.values.map(\.call)
            await MainActor.run {
                for call in allCalls {
                    call.end(
                        reason: .failed,
                        by: .local,
                        sendSignal: true,
                        recordHistory: true,
                        completion: nil,
                    )
                }
            }
        }
    }
    
    private func makeConnectionCompletion(call: Call, responder: ActionResponder) -> Call.Completion {
        { [weak self] error in
            guard let error else {
                responder.fulfill()
                return
            }
            call.logger.error(category: "CallService", message: "[\(call.uuidString)] Failed to start connecting: \(error)")
            if call.isOutgoing && call.state != .disconnecting {
                Task { [weak self] in
                    await self?.emitUIEvent(.presentError(error))
                }
            }
            // Does nothing if it's failed because of the call has been ended
            call.end(
                reason: .failed,
                by: .local,
                sendSignal: true,
                recordHistory: true,
            ) {
                responder.fail()
            }
        }
    }
    
    private func handleCallEvent(id: UUID, event: Call.Event) async {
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
                    await callSystem.stopRingtone()
                }
                if entry.call is OutgoingPeerCall {
                    await callSystem.reportOutgoingConnecting(id: id)
                }
            case .connected:
                if oldState == .connecting {
                    await callSystem.vibrateOnce()
                }
                if entry.call is OutgoingPeerCall {
                    await callSystem.reportOutgoingConnected(id: id)
                }
            case .disconnecting:
                if isRingtoneOwner {
                    await callSystem.stopRingtone()
                }
            }
            
        case let .localizedNameUpdated(name):
            await callSystem.updateCall(id: id, localizedName: name)
            
        case let .ended(reason, side):
            await finishCall(id: id, reason: reason, side: side)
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
    
    private func syncVoIPTokenIfNeeded(_ state: VoIPTokenState) async {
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
        await client.managedTaskQueue.cancel(key: SyncVoIPTokenTask.taskKey)
        guard !isInvalidated else {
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
                markCallUUIDHandled(uuid)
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
        operation: @escaping @Sendable () async -> Void,
    ) {
        let id = UUID()
        let previous = signalTasks[key]?.task
        let task = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled else {
                return
            }
            await operation()
            await self?.removeSignalTask(id: id, for: key)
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
        let isHandledByPush = await callSystem.waitForPendingAdoption(key: key)
        guard !isInvalidated, !Task.isCancelled else {
            return
        }
        let isEndedByPush = isHandledByPush && keyIndex[key] == nil
        let isListPendingMessage = signal.source == BlazeMessage.Action.listPendingMessages.rawValue
        let createdAt = Date(rfc3339: signal.createdAt)
        let isTimedOut = createdAt.map { -$0.timeIntervalSinceNow >= Call.timeoutInterval } ?? true
        
        switch signal.category {
        case .webRTCAudioOffer:
            guard case let .peer(uuid) = key else {
                return
            }
            guard signal.quoteMessageID.isEmpty else {
                await handlePeerRestartOffer(signal: signal, uuid: uuid)
                return
            }
            guard !isEndedByPush, !endedCallIDs.contains(uuid) else {
                client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Drop offer, call has ended")
                return
            }
            guard isListPendingMessage && entries[uuid] == nil else {
                await handlePeerOffer(signal: signal, uuid: uuid)
                return
            }
            if isTimedOut {
                client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Offer from LIST_PENDING is timed out")
                let draft = LocalCallHistoryDraft(
                    messageID: signal.messageID,
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: .webRTCAudioCancel,
                    mediaDuration: 0,
                    status: .delivered,
                    quoteMessageID: nil,
                    createdAt: createdAt == nil ? Date().rfc3339String() : signal.createdAt,
                    isDisappearing: false,
                )
                _ = try? await client.recordCallHistoryMessage(draft)
            } else {
                pendingOffers[uuid]?.task.cancel()
                let task = Task { [weak self] in
                    do {
                        try await Task.sleep(for: Self.listPendingMessageDelay)
                    } catch {
                        return
                    }
                    await self?.enqueueSignalTask(for: key) { [weak self] in
                        await self?.flushPendingOffer(uuid: uuid, signal: signal)
                    }
                }
                pendingOffers[uuid] = PendingOfferEntry(task: task, candidates: [])
                client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Offer from LIST_PENDING buffered")
            }
            
        case .webRTCAudioAnswer:
            await handlePeerAnswer(signal: signal)
            
        case .webRTCAudioCancel, .webRTCAudioDecline, .webRTCAudioBusy, .webRTCAudioFailed, .webRTCAudioEnd:
            guard case let .peer(uuid) = key else {
                return
            }
            if let pending = pendingOffers.removeValue(forKey: uuid) {
                pending.task.cancel()
                let draft = LocalCallHistoryDraft(
                    messageID: signal.quoteMessageID,
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: signal.category,
                    mediaDuration: 0,
                    status: .delivered,
                    quoteMessageID: nil,
                    createdAt: signal.createdAt,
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
                await handlePeerCandidate(callUUID: uuid, signal: signal)
            }
            
        case .krakenPublish:
            await handleKrakenPublish(signal: signal)
            
        case .krakenInvite:
            guard !isEndedByPush else {
                client.logs.call.info(category: "CallService", message: "[\(signal.conversationID)] Drop invitation, call has ended")
                return
            }
            // The notification extension may have received the invitation long before the app gets it
            if isTimedOut && (isListPendingMessage || signal.fromPendingHandoff) {
                let draft = LocalCallHistoryDraft(
                    messageID: UUID().uuidString.lowercased(),
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: .krakenInvite,
                    mediaDuration: nil,
                    status: .read,
                    quoteMessageID: nil,
                    createdAt: createdAt == nil ? Date().rfc3339String() : signal.createdAt,
                    isDisappearing: false,
                )
                _ = try? await client.recordCallHistoryMessage(draft)
                client.logs.call.info(category: "CallService", message: "[\(signal.conversationID)] Outdated invitation saved to db")
            } else {
                await handleGroupInvitation(signal: signal)
            }
            
        case .krakenEnd:
            await handleKrakenEnd(signal: signal)
            
        case .krakenCancel:
            await handleKrakenCancel(signal: signal)
            
        case .krakenDecline:
            await handleKrakenDecline(signal: signal)
            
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
            await handlePeerCandidate(callUUID: uuid, signal: candidate)
        }
    }
    
}

// MARK: - Peer Call Handlers
extension CallService {
    
    private func handlePeerRestartOffer(signal: IncomingCallSignal, uuid: UUID) async {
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
        await takeRemoteOffer(sdp, call: call)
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
        let claim = await callSystem.claimIncomingCall(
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
            await MainActor.run {
                existing.remoteUser = user
            }
            await callSystem.activateAudioSession()
            await takeRemoteOffer(sdp, call: existing)
            
        case let .reserved(reservedUUID):
            let call = await MainActor.run {
                IncomingPeerCall(uuid: reservedUUID, client: client, remoteUser: user)
            }
            guard await storeCall(call, key: .peer(reservedUUID), keepAlive: nil) else {
                await callSystem.reportCallEnded(id: reservedUUID, reason: .failed, side: .local)
                return
            }
            client.logs.call.info(category: "CallService", message: "New incoming peer call from: \(user.fullName), uuid: \(reservedUUID.uuidString.lowercased())")
            await takeRemoteOffer(sdp, call: call)
            // It may wait for the user to grant microphone permission. Don't block signals of this call.
            Task {
                await self.reportIncomingCall(call, metadata: metadata)
            }
        }
    }
    
    /// Doesn't wait for the connection if the call has been answered.
    private func takeRemoteOffer(_ sdp: RTCSessionDescription, call: IncomingPeerCall) async {
        await MainActor.run {
            call.takeRemoteSDP(sdp) { error in
                guard let error else {
                    return
                }
                call.logger.error(category: "CallService", message: "[\(call.uuidString)] Failed to take remote SDP from offer: \(error)")
                call.end(
                    reason: .failed,
                    by: .local,
                    sendSignal: true,
                    recordHistory: true,
                    completion: nil,
                )
            }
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
        await MainActor.run {
            call.takeRemoteAnswer(sdp: sdp) { error in
                guard let error else {
                    return
                }
                call.logger.error(category: "CallService", message: "[\(call.uuidString)] Failed to take remote SDP from answer: \(error)")
                call.end(
                    reason: .failed,
                    by: .local,
                    sendSignal: true,
                    recordHistory: true,
                    completion: nil,
                )
            }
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
        )
    }
    
    private func handlePeerCandidate(callUUID: UUID, signal: IncomingCallSignal) async {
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
        await MainActor.run {
            call.addRemoteCandidates(newCandidates)
        }
    }
    
}

// MARK: - Group Call Handlers
extension CallService {
    
    private func handleKrakenPublish(signal: IncomingCallSignal) async {
        client.logs.call.info(category: "CallService", message: "Got publish from: \(signal.userID), conversation: \(signal.conversationID)")
        let userID = signal.userID
        let conversationID = signal.conversationID
        let call = groupCall(for: conversationID)
        await MainActor.run {
            membersManager.addMember(with: userID, toConversationWith: conversationID)
            call?.subscribe(to: .user(userID))
        }
    }
    
    private func handleGroupInvitation(signal: IncomingCallSignal) async {
        guard !isInvalidated else {
            return
        }
        if let existing = groupCall(for: signal.conversationID) {
            await MainActor.run {
                if existing.state == .incoming {
                    existing.appendInviter(with: signal.userID)
                }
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
        let claim = await callSystem.claimIncomingCall(
            key: .group(conversationID: signal.conversationID),
            metadata: metadata,
        )
        switch claim {
        case .alreadyHandled:
            client.logs.call.info(category: "CallService", message: "[\(signal.conversationID)] Drop invitation, call has been handled via push")
            
        case let .alreadyAdopted(existingUUID):
            if let existing = entries[existingUUID]?.call as? GroupCall {
                await MainActor.run {
                    if existing.state == .incoming {
                        existing.appendInviter(with: signal.userID)
                    }
                }
            }
            
        case let .reserved(reservedUUID):
            client.logs.call.info(category: "CallService", message: "New group call from WebSocket")
            let currentUser = currentUserItem
            let call = await MainActor.run {
                GroupCall(
                    uuid: reservedUUID,
                    client: client,
                    membersManager: membersManager,
                    conversation: conversation,
                    currentUser: currentUser,
                    isOutgoing: false,
                    inviters: inviters,
                    invitees: [],
                )
            }
            guard await storeCall(call, key: .group(conversationID: signal.conversationID), keepAlive: nil) else {
                await callSystem.reportCallEnded(id: reservedUUID, reason: .failed, side: .local)
                return
            }
            let reportMetadata = CallDisplayMetadata(
                handleValue: conversation.conversationId,
                localizedName: await MainActor.run { call.localizedName },
                isGroup: true,
            )
            // It may wait for the user to grant microphone permission. Don't block signals of this call.
            Task {
                guard await self.reportIncomingCall(call, metadata: reportMetadata) else {
                    return
                }
                await MainActor.run {
                    if call.state == .incoming {
                        call.scheduleUnansweredTimer()
                    }
                }
                let draft = LocalCallHistoryDraft(
                    messageID: UUID().uuidString.lowercased(),
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: .krakenInvite,
                    mediaDuration: nil,
                    status: .read,
                    quoteMessageID: nil,
                    createdAt: signal.createdAt,
                    isDisappearing: false,
                )
                _ = try? await client.recordCallHistoryMessage(draft)
            }
        }
    }
    
    private func handleKrakenEnd(signal: IncomingCallSignal) async {
        client.logs.call.info(category: "CallService", message: "KRAKEN_END from \(signal.userID)")
        let userID = signal.userID
        let conversationID = signal.conversationID
        let call = groupCall(for: conversationID)
        await MainActor.run {
            membersManager.removeMember(with: userID, fromConversationWith: conversationID)
            call?.reportEnd(fromUserWith: userID)
        }
    }
    
    private func handleKrakenCancel(signal: IncomingCallSignal) async {
        client.logs.call.info(category: "CallService", message: "KRAKEN_CANCEL from \(signal.userID)")
        let userID = signal.userID
        let createdAt = signal.createdAt
        let call = groupCall(for: signal.conversationID)
        await MainActor.run {
            call?.reportCancel(fromUserWith: userID, createdAt: createdAt)
        }
    }
    
    private func handleKrakenDecline(signal: IncomingCallSignal) async {
        client.logs.call.info(category: "CallService", message: "KRAKEN_DECLINE from \(signal.userID)")
        let userID = signal.userID
        let conversationID = signal.conversationID
        let createdAt = signal.createdAt
        let call = groupCall(for: conversationID)
        await MainActor.run {
            membersManager.removeMember(with: userID, fromConversationWith: conversationID)
            call?.reportDecline(fromUserWith: userID, createdAt: createdAt)
        }
    }
    
}

// MARK: - Internal Entry & Stream Helpers
extension CallService {
    
    /// Every call must be stored with this function before it's reported to the system.
    /// - Returns: `false` if this service is invalidated, or there is already a call with the same key.
    ///   `call` is ended without any signal in this case.
    private func storeCall(
        _ call: Call,
        key: CallKey,
        keepAlive: ProcessKeepAliveToken?,
    ) async -> Bool {
        let id = call.uuid
        let token = keepAlive ?? callSystem.acquireCallKeepAlive(id: id)
        await client.beginCallMessaging(id: id)
        var lease = CallRuntimeLease(
            id: id,
            keepAlive: token,
            hasBegunMessaging: true,
        )
        // Subscribe before the call is able to be ended
        let events = await MainActor.run { call.events() }
        guard !isInvalidated, keyIndex[key] == nil else {
            client.logs.call.warning(category: "CallService", message: "Drop call: \(id), is invalidated: \(isInvalidated)")
            await call.end(
                reason: .failed,
                by: .local,
                sendSignal: false,
                recordHistory: false,
            )
            await lease.release(client: client)
            return false
        }
        let observationTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else {
                    return
                }
                await self?.handleCallEvent(id: id, event: event)
            }
        }
        entries[id] = CallEntry(
            id: id,
            key: key,
            call: call,
            lease: lease,
            observationTask: observationTask,
        )
        keyIndex[key] = id
        syncSnapshotLock()
        return true
    }
    
    /// - Returns: Whether the call is ringing.
    @discardableResult
    private func reportIncomingCall(_ call: Call, metadata: CallDisplayMetadata) async -> Bool {
        do {
            let shouldPresentUI = try await callSystem.reportIncomingCall(id: call.uuid, metadata: metadata)
            if shouldPresentUI, entries[call.uuid] != nil {
                emitUIEvent(.presentCallInterface(call, animated: true))
            }
            return true
        } catch {
            client.logs.call.info(category: "CallService", message: "Incoming call blocked: \(error)")
            switch error {
            case .microphonePermissionDenied:
                emitUIEvent(.microphoneDeniedOnIncomingCall)
            default:
                break
            }
            await call.end(
                reason: Call.EndedReason(error: error),
                by: .local,
                sendSignal: true,
                recordHistory: true,
            )
            return false
        }
    }
    
    private func finishCall(
        id: UUID,
        reason: Call.EndedReason,
        side: Call.EndedSide,
    ) async {
        guard var entry = entries.removeValue(forKey: id) else {
            return
        }
        endedCallIDs.insert(id)
        if keyIndex[entry.key] == id {
            keyIndex.removeValue(forKey: entry.key)
        }
        if activeCallID == id {
            activeCallID = nil
        }
        syncSnapshotLock()
        await callSystem.reportCallEnded(id: id, reason: reason, side: side)
        if entries.isEmpty {
            emitUIEvent(.dismissCallInterface)
            await callSystem.deactivateAudioIfIdle()
        }
        // It takes seconds to stop messaging in background. Release after the system knows the call is ended.
        await entry.lease.release(client: client)
    }
    
    private func groupCall(for conversationID: String) -> GroupCall? {
        guard let uuid = keyIndex[.group(conversationID: conversationID)] else {
            return nil
        }
        return entries[uuid]?.call as? GroupCall
    }
    
    private func markCallUUIDHandled(_ uuid: UUID) {
        snapshotLock.withLock { state in
            state.handledUUIDs.insert(uuid)
        }
    }
    
    private func syncSnapshotLock() {
        let hasCall = !entries.isEmpty
        let activeUUID = activeCallID
        snapshotLock.withLock { state in
            state.hasCall = hasCall
            state.activeCallUUID = activeUUID
        }
    }
    
    private func emitUIEvent(_ event: CallUIEvent) {
        for continuation in uiEventContinuations.values {
            continuation.yield(event)
        }
    }
    
    private func removeUIEventContinuation(id: UUID) {
        uiEventContinuations.removeValue(forKey: id)
    }
    
}
