import Foundation
import os
import WebRTC
import MixinClient

@MainActor
final class GroupCall: Call {
    
    enum Subscription: Equatable {
        
        case myself
        case user(String)
        
        func userID(currentUserID: String) -> String {
            switch self {
            case .myself:
                currentUserID
            case let .user(id):
                id
            }
        }
        
    }
    
    static let maxNumberOfMembers = 256
    static let maxNumberOfKrakenRetries: UInt = 30
    
    private static let nonRetryableErrors: [APIResponseError] = [
        .peerNotFound, .peerClosed, .trackNotFound, .roomFull, .invalidTransition,
    ]
    
    let conversation: ConversationItem
    let conversationName: String
    let membersDataSource: GroupCallMembersDataSource
    
    private let retryInterval: Duration = .seconds(3)
    private let krakenRetryDelay: Duration = .seconds(2)
    private let krakenRPCTimeout: Duration = .seconds(10)
    private let terminalSignalBudget: Duration = .seconds(5)
    private let terminalSignalRetryDelay: Duration = .milliseconds(500)
    private let speakingStatusPollingInterval: TimeInterval = 0.6
    private let membersManager: GroupCallMembersManager
    private let cachedDecryptorKeys = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])
    
    private var frameKey: Data?
    private var frameKeyInitTask: Task<Void, Never>?
    private var trackID: String?
    private var pendingInvitees: [UserItem] // Invite and clear after first connection
    private var pendingCandidates: [String] = [] // Plain JSON strings; KrakenRequest base64-encodes on wire
    private var connectionGeneration: UInt = 0
    private var connectTask: Task<Void, any Error>?
    private var signalingTailTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?
    private var connectionTasks: [UUID: Task<Void, Never>] = [:]
    private var callTasks: [UUID: Task<Void, Never>] = [:]
    
    private var inviters: [UserItem] {
        didSet {
            guard state == .incoming, !inviters.isEmpty else {
                return
            }
            localizedName = Self.localizedInvitationName(inviters: inviters)
        }
    }
    
    private weak var speakingTimer: Timer?
    
    init(
        uuid: UUID,
        client: MixinClient,
        membersManager: GroupCallMembersManager,
        conversation: ConversationItem,
        currentUser: UserItem?,
        isOutgoing: Bool,
        inviters: [UserItem],
        invitees: [UserItem],
    ) {
        let conversationName = conversation.getConversationName()
        let localizedName: String = if isOutgoing {
            conversationName
        } else if inviters.isEmpty {
            conversationName
        } else {
            Self.localizedInvitationName(inviters: inviters)
        }
        
        self.membersManager = membersManager
        self.conversation = conversation
        self.conversationName = conversationName
        self.membersDataSource = GroupCallMembersDataSource(
            client: client,
            membersManager: membersManager,
            conversationID: conversation.conversationId,
            currentUser: currentUser,
            inviters: inviters,
            invitees: invitees,
        )
        self.inviters = inviters
        self.pendingInvitees = invitees
        super.init(
            uuid: uuid,
            conversationID: conversation.conversationId,
            client: client,
            isOutgoing: isOutgoing,
            state: isOutgoing ? .outgoing : .incoming,
            localizedName: localizedName,
        )
        
        rtcClient.setDelegate(self)
        log(.info, "Initialized with cid: \(conversation.conversationId)")
        initializeFrameKey()
    }
    
    override func connect() async throws {
        try await connect(isRestarting: false)
    }
    
    override func willEnd() {
        endSpeakingStatusPolling()
        frameKeyInitTask?.cancel()
        frameKeyInitTask = nil
        rebuildTask?.cancel()
        rebuildTask = nil
        cancelConnectionTasks()
        for task in callTasks.values {
            task.cancel()
        }
        callTasks.removeAll()
    }
    
    override func performEnd(
        reason: EndedReason,
        by side: EndedSide,
        sendSignal: Bool,
        recordHistory: Bool,
    ) async {
        let currentTrackID = trackID
        let currentInviterIDs = inviters.map(\.userId)
        if side == .local && sendSignal {
            let deadline = ContinuousClock.now.advanced(by: terminalSignalBudget)
            switch reason {
            case .declined:
                await withTaskGroup(of: Void.self) { group in
                    for userID in currentInviterIDs {
                        let decline = KrakenRequest(
                            callUUID: uuid,
                            conversationID: conversationId,
                            trackID: currentTrackID,
                            action: .decline(recipientID: userID),
                        )
                        group.addTask {
                            await self.sendTerminalKrakenRequest(decline, deadline: deadline)
                        }
                    }
                }
            case .cancelled:
                if recordHistory {
                    let draft = LocalCallHistoryDraft.groupCall(
                        conversationID: conversationId,
                        userID: client.userID,
                        category: .krakenCancel,
                        createdAt: Date().rfc3339String(),
                    )
                    _ = try? await client.recordCallHistoryMessage(draft)
                }
                let cancel = KrakenRequest(
                    callUUID: uuid,
                    conversationID: conversationId,
                    trackID: currentTrackID,
                    action: .cancel,
                )
                await sendTerminalKrakenRequest(cancel, deadline: deadline)
            default:
                let end = KrakenRequest(
                    callUUID: uuid,
                    conversationID: conversationId,
                    trackID: currentTrackID,
                    action: .end,
                )
                await sendTerminalKrakenRequest(end, deadline: deadline)
            }
        }
        log(.info, "End completed")
    }
    
    override func scheduleUnansweredTimer() {
        super.scheduleUnansweredTimer()
        assert(!isOutgoing, "Do not schedule unanswered timer for outgoing group calls. Invitees should have their own timers")
    }
    
    func appendInviter(with userID: String) {
        guard state != .disconnecting else {
            return
        }
        guard !inviters.contains(where: { $0.userId == userID }) else {
            return
        }
        trackCallTask { [weak self] in
            guard let self else {
                return
            }
            guard let inviter = try? await self.client.users.fetchItem(id: userID) else {
                return
            }
            guard !Task.isCancelled, self.state != .disconnecting else {
                return
            }
            guard !self.inviters.contains(where: { $0.userId == userID }) else {
                return
            }
            self.inviters.append(inviter)
        }
    }
    
    func reportCancel(fromUserWith userID: String, createdAt: String) {
        guard state != .disconnecting else {
            return
        }
        if let index = inviters.firstIndex(where: { $0.userId == userID }) {
            inviters.remove(at: index)
            if state == .incoming && inviters.isEmpty {
                end(
                    reason: .cancelled,
                    by: .remote,
                    sendSignal: false,
                    recordHistory: true,
                )
            }
        } else {
            membersDataSource.reportStopInviting(with: userID)
            let draft = LocalCallHistoryDraft.groupCall(
                conversationID: conversationId,
                userID: userID,
                category: .krakenCancel,
                createdAt: createdAt,
            )
            Task { [client] in
                _ = try? await client.recordCallHistoryMessage(draft)
            }
        }
    }
    
    func invite(members: [UserItem]) {
        guard !members.isEmpty else {
            return
        }
        trackCallTask { [weak self] in
            guard let self else {
                return
            }
            let inCallMemberIDs = await self.membersManager.requestMemberIDs(forConversationWith: self.conversationId)
            guard !Task.isCancelled, self.state != .disconnecting else {
                return
            }
            guard let trackID = self.trackID else {
                self.log(.warning, "Skipping invite without active trackID")
                return
            }
            let filteredMembers = members.filter { item in
                !inCallMemberIDs.contains(item.userId)
            }
            guard !filteredMembers.isEmpty else {
                return
            }
            let userIDs = filteredMembers.map(\.userId)
            self.log(.info, "Inviting: \(filteredMembers.map(\.fullName))")
            self.membersDataSource.reportInviting(with: filteredMembers)
            self.trackCallTask { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(Call.timeoutInterval))
                } catch {
                    return
                }
                guard let self, self.state != .disconnecting else {
                    return
                }
                for userID in userIDs {
                    self.membersDataSource.reportStopInviting(with: userID)
                }
            }
            let invitation = KrakenRequest(
                callUUID: self.uuid,
                conversationID: self.conversationId,
                trackID: trackID,
                action: .invite(recipientIDs: userIDs),
            )
            _ = await self.sendKrakenRequestWithRetry(invitation)
        }
    }
    
    func reportDecline(fromUserWith userID: String, createdAt: String) {
        guard state != .disconnecting else {
            return
        }
        membersDataSource.reportStopInviting(with: userID)
        let draft = LocalCallHistoryDraft.groupCall(
            conversationID: conversationId,
            userID: userID,
            category: .krakenDecline,
            createdAt: createdAt,
        )
        Task { [client] in
            _ = try? await client.recordCallHistoryMessage(draft)
        }
    }
    
    func reportEnd(fromUserWith userID: String) {
        guard state != .disconnecting else {
            return
        }
        membersDataSource.removeMember(with: userID, onlyIfNotConnected: false)
    }
    
    func handleSenderKeyChanged(userID: String, sessionID: String) {
        guard state != .disconnecting else {
            return
        }
        trackCallTask { [weak self] in
            guard let self else {
                return
            }
            self.log(.info, "Updating sender key for uid: \(userID.isEmpty ? "(null)" : userID), sid: \(sessionID.isEmpty ? "(null)" : sessionID)")
            if !userID.isEmpty, userID != self.client.userID {
                if !sessionID.isEmpty {
                    let decryptorKey = await self.loadFrameKey(userID: userID, sessionID: sessionID)
                    self.updateDecryptorKeyCache(decryptorKey, userID: userID, sessionID: sessionID)
                    guard !Task.isCancelled, self.state != .disconnecting else {
                        return
                    }
                    if let isTrackEnabled = self.rtcClient.setFrameDecryptorKey(
                        decryptorKey,
                        forReceiverWith: userID,
                        sessionID: sessionID,
                    ) {
                        self.membersDataSource.setMember(with: userID, isTrackDisabled: !isTrackEnabled)
                    }
                } else {
                    try? await self.client.ensureSenderKeysDistributed(
                        conversationID: self.conversationId,
                        deadline: nil,
                    )
                }
            } else {
                try? await self.client.ensureSenderKeysDistributed(
                    conversationID: self.conversationId,
                    deadline: nil,
                )
                guard !Task.isCancelled, self.state != .disconnecting else {
                    return
                }
                self.frameKey = await self.loadFrameKey(userID: self.client.userID, sessionID: nil)
                if let key = self.frameKey {
                    self.rtcClient.setFrameEncryptorKey(key)
                } else {
                    self.log(.error, "SignalProtocol reports no sender key")
                }
            }
        }
    }
    
}

// MARK: - Speaking Status Polling
extension GroupCall {
    
    func beginSpeakingStatusPolling() {
        guard speakingTimer == nil else {
            return
        }
        let timer = Timer.scheduledTimer(withTimeInterval: speakingStatusPollingInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rtcClient.audioLevels { [weak self] levels in
                    self?.membersDataSource.updateMembers(with: levels)
                }
            }
        }
        speakingTimer = timer
    }
    
    func endSpeakingStatusPolling() {
        speakingTimer?.invalidate()
        speakingTimer = nil
        membersDataSource.updateMembers(with: [:])
    }
    
}

// MARK: - Connection & Kraken Signaling
extension GroupCall {
    
    func connect(isRestarting: Bool) async throws {
        guard state != .disconnecting else {
            throw CallError.invalidState(description: "Connecting a disconnecting group call")
        }
        state = isRestarting ? .restarting : .connecting
        invalidateUnansweredTimer()
        localizedName = conversationName
        membersDataSource.setMember(with: client.userID, isConnected: false)
        
        connectTask?.cancel()
        let task = Task<Void, any Error> { @MainActor [weak self] in
            guard let self else {
                throw CallError.invalidState(description: "Call deallocated")
            }
            if let initTask = self.frameKeyInitTask {
                await initTask.value
            }
            guard !Task.isCancelled, self.state != .disconnecting else {
                throw CallError.invalidState(description: "Cancelled before offer")
            }
            let sdp: String
            do {
                sdp = try await self.rtcClient.offer(key: self.frameKey, restartIce: isRestarting)
            } catch {
                self.log(.error, "Failed to make offer: \(error)")
                throw error
            }
            guard !Task.isCancelled, self.state != .disconnecting else {
                throw CallError.invalidState(description: "Cancelled after offer")
            }
            let publish = KrakenRequest(
                callUUID: self.uuid,
                conversationID: self.conversationId,
                trackID: self.trackID,
                action: isRestarting ? .restart(sdp: sdp) : .publish(sdp: sdp),
            )
            switch await self.requestKrakenSDP(publish) {
            case let .failure(error):
                switch error {
                case .peerNotFound, .trackNotFound:
                    self.log(.warning, "Failed to publish: \(error)")
                    if self.rebuildTask != nil {
                        throw error
                    }
                    self.rebuild()
                case .peerClosed:
                    if self.rebuildTask != nil {
                        throw error
                    }
                    self.rebuild()
                default:
                    self.log(.error, "Failed to publish: \(error)")
                    throw error
                }
            case let .success((trackID, remoteSDP)):
                guard !Task.isCancelled, self.state != .disconnecting else {
                    throw CallError.invalidState(description: "Disconnected after publish")
                }
                self.log(.info, "Got track id from publish response")
                self.trackID = trackID
                let sdpError: (any Error)?
                do {
                    try await self.rtcClient.setRemoteSDP(remoteSDP)
                    self.log(.info, "SDP from publish response is set")
                    self.subscribe(to: .myself)
                    sdpError = nil
                } catch {
                    self.log(.error, "Failed to set remote SDP: \(error)")
                    sdpError = error
                }
                let candidates = self.pendingCandidates
                self.pendingCandidates = []
                for candidate in candidates {
                    let trickle = KrakenRequest(
                        callUUID: self.uuid,
                        conversationID: self.conversationId,
                        trackID: trackID,
                        action: .trickle(candidate: candidate),
                    )
                    self.log(.info, "Request \(trickle.action.debugDescription)")
                    self.trackConnectionTask { [weak self] in
                        _ = await self?.sendKrakenRequestWithRetry(trickle)
                    }
                }
                let invitees = self.pendingInvitees
                self.pendingInvitees = []
                self.invite(members: invitees)
                if let sdpError {
                    throw sdpError
                }
            }
        }
        connectTask = task
        defer {
            if connectTask == task {
                connectTask = nil
            }
        }
        try await task.value
    }
    
    func subscribe(to subscription: Subscription) {
        guard state != .disconnecting else {
            return
        }
        let generation = connectionGeneration
        enqueueSignalingStep(generation: generation) { [weak self] in
            guard let self else {
                return
            }
            await self.performSubscribe(to: subscription, generation: generation)
        }
    }
    
    private func performSubscribe(to subscription: Subscription, generation: UInt) async {
        guard isCurrentConnection(generation) else {
            return
        }
        if case let .user(userID) = subscription,
           let item = try? await client.users.fetchItem(id: userID)
        {
            guard isCurrentConnection(generation) else {
                return
            }
            membersDataSource.addMember(item)
        }
        let targetUserID = subscription.userID(currentUserID: client.userID)
        while isCurrentConnection(generation) {
            guard (trackID != nil && state != .restarting) || subscription == .myself else {
                log(.warning, "Not subscribing: \(subscription), trackID: \(trackID ?? "(null)"), state: \(state)")
                return
            }
            let subscribe = KrakenRequest(
                callUUID: uuid,
                conversationID: conversationId,
                trackID: trackID,
                action: .subscribe,
            )
            switch await requestKrakenSDP(subscribe) {
            case let .success((_, sdp)) where sdp.type == .offer:
                do {
                    try await rtcClient.setRemoteSDP(sdp)
                    guard isCurrentConnection(generation) else {
                        return
                    }
                    log(.info, "SDP from subscribe response is set")
                    membersDataSource.setMember(with: targetUserID, isConnected: true)
                    await performAnswer(generation: generation)
                    return
                } catch {
                    log(.error, "Failed to set sdp from subscribe response: \(error)")
                    do {
                        try await Task.sleep(for: retryInterval)
                    } catch {
                        return
                    }
                }
            case .success, .failure(.invalidJSEP):
                guard isCurrentConnection(generation) else {
                    return
                }
                membersDataSource.setMember(with: targetUserID, isConnected: true)
                log(.info, "Subscribe responded with a non-offer sdp")
                return
            case let .failure(error):
                guard isCurrentConnection(generation) else {
                    return
                }
                switch error {
                case .invalidKrakenResponse:
                    log(.info, "Invalid subscribe response. Drop it")
                case .peerClosed, .invalidTransition:
                    log(.warning, "Subscribe responded with \(error)")
                    rebuild()
                case .peerNotFound, .trackNotFound:
                    log(.warning, "Subscribe responded with \(error)")
                default:
                    log(.info, "Subscribing result reports \(error)")
                    fail()
                }
                return
            }
        }
    }
    
    private func performAnswer(generation: UInt) async {
        while isCurrentConnection(generation) {
            do {
                let sdpJSON = try await rtcClient.answer()
                guard isCurrentConnection(generation) else {
                    return
                }
                let answer = KrakenRequest(
                    callUUID: uuid,
                    conversationID: conversationId,
                    trackID: trackID,
                    action: .answer(sdp: sdpJSON),
                )
                log(.info, "Request \(answer.action.debugDescription)")
                _ = await sendKrakenRequestWithRetry(answer)
                return
            } catch {
                log(.info, "Failed to generate answer: \(error)")
                do {
                    try await Task.sleep(for: retryInterval)
                } catch {
                    return
                }
            }
        }
    }
    
    // Group call is rebuilt when a request responds with 5002002 peerClosed.
    private func rebuild() {
        guard state != .disconnecting, rebuildTask == nil else {
            return
        }
        rebuildTask = Task { @MainActor [weak self] in
            defer {
                self?.rebuildTask = nil
            }
            guard let self else {
                return
            }
            var attempt: UInt = 0
            while !Task.isCancelled && self.state != .disconnecting {
                self.log(.error, "Rebuilding (attempt \(attempt + 1))")
                self.state = .restarting
                self.cancelConnectionTasks()
                self.rtcClient.close(permanently: false)
                self.trackID = nil
                self.pendingCandidates = []
                do {
                    try await self.connect(isRestarting: false)
                    return
                } catch {
                    guard !Task.isCancelled, self.state != .disconnecting else {
                        return
                    }
                    self.log(.error, "Failed to rebuild call: \(error)")
                    if case CallError.roomFull = error {
                        self.fail()
                        return
                    }
                    attempt += 1
                    guard attempt < Self.maxNumberOfKrakenRetries else {
                        self.log(.error, "Giving up rebuilding after \(attempt) attempts")
                        self.fail()
                        return
                    }
                    do {
                        try await Task.sleep(for: self.retryInterval)
                    } catch {
                        return
                    }
                }
            }
        }
    }
    
}

// MARK: - WebRTCClientDelegate
extension GroupCall: WebRTCClientDelegate {
    
    func webRTCClient(_ client: WebRTCClient, didGenerateLocalCandidate candidate: RTCIceCandidate) {
        guard let json = candidate.jsonString else {
            return
        }
        if let trackID = trackID, state != .restarting {
            let trickle = KrakenRequest(
                callUUID: uuid,
                conversationID: conversationId,
                trackID: trackID,
                action: .trickle(candidate: json),
            )
            log(.info, "Request \(trickle.action.debugDescription)")
            trackConnectionTask { [weak self] in
                _ = await self?.sendKrakenRequestWithRetry(trickle)
            }
        } else {
            pendingCandidates.append(json)
        }
    }
    
    func webRTCClientDidConnected(_ client: WebRTCClient) {
        guard state != .disconnecting else {
            log(.info, "WebRTCClient reports connected on disconnecting state. Ignore it")
            return
        }
        membersDataSource.setMember(with: self.client.userID, isConnected: true)
        if connectedDate == nil {
            connectedDate = Date()
        }
        state = .connected
    }
    
    func webRTCClient(_ client: WebRTCClient, didChangeIceConnectionStateTo newState: RTCIceConnectionState) {
        let stateDescription: String = switch newState {
        case .new:
            "new"
        case .checking:
            "checking"
        case .connected:
            "connected"
        case .completed:
            "completed"
        case .failed:
            "failed"
        case .disconnected:
            "disconnected"
        case .closed:
            "closed"
        case .count:
            "count"
        @unknown default:
            "\(newState.rawValue)"
        }
        log(.info, "ICE connection state: \(stateDescription)")
        guard state == .connected, newState == .failed else {
            return
        }
        log(.warning, "Restarting call because ICE connection failed")
        state = .restarting
        trackConnectionTask { [weak self] in
            guard let self else {
                return
            }
            do {
                try await self.connect(isRestarting: true)
            } catch {
                guard !Task.isCancelled, self.state != .disconnecting else {
                    return
                }
                self.log(.error, "Failed to restart: \(error)")
                self.rebuild()
            }
        }
    }
    
    nonisolated func webRTCClient(
        _ client: WebRTCClient,
        cachedSenderPublicKeyForUserWith userID: String,
        sessionID: String,
    ) -> Data? {
        let key = StreamId(userId: userID, sessionId: sessionID).rawValue
        return cachedDecryptorKeys.withLock { $0[key] }
    }
    
    func webRTCClient(_ client: WebRTCClient, didAddReceiverWith streamID: StreamId, needsDecryptorKey: Bool) {
        membersManager.addMember(with: streamID.userId, toConversationWith: conversationId)
        membersDataSource.setMember(with: streamID.userId, isConnected: true)
        guard needsDecryptorKey else {
            membersDataSource.setMember(with: streamID.userId, isTrackDisabled: false)
            return
        }
        let generation = connectionGeneration
        trackConnectionTask { [weak self] in
            guard let self, self.isCurrentConnection(generation) else {
                return
            }
            let frameKey = await self.loadFrameKey(userID: streamID.userId, sessionID: streamID.sessionId)
            self.updateDecryptorKeyCache(frameKey, userID: streamID.userId, sessionID: streamID.sessionId)
            guard self.isCurrentConnection(generation) else {
                return
            }
            if let frameKey {
                if let isTrackEnabled = self.rtcClient.setFrameDecryptorKey(
                    frameKey,
                    forReceiverWith: streamID.userId,
                    sessionID: streamID.sessionId,
                ) {
                    self.membersDataSource.setMember(with: streamID.userId, isTrackDisabled: !isTrackEnabled)
                }
            } else {
                self.membersDataSource.setMember(with: streamID.userId, isTrackDisabled: true)
                self.log(.warning, "Request resend key for track disabled stream: \(streamID)")
                try? await self.client.requestResendSenderKey(
                    conversationID: self.conversationId,
                    recipientID: streamID.userId,
                    messageID: nil,
                    sessionID: streamID.sessionId,
                )
            }
        }
    }
    
}

// MARK: - Private Helpers
extension GroupCall {
    
    private static func localizedInvitationName(inviters: [UserItem]) -> String {
        let names = inviters.map(\.fullName).joined(separator: ", ")
        return R.string.localizable.chat_group_call_invite(names)
    }
    
    private func initializeFrameKey() {
        log(.info, "Initializing frame key")
        frameKeyInitTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            try? await self.client.ensureSenderKeysDistributed(
                conversationID: self.conversationId,
                deadline: nil,
            )
            guard !Task.isCancelled, self.state != .disconnecting else {
                return
            }
            self.frameKey = await self.loadFrameKey(userID: self.client.userID, sessionID: nil)
            self.log(.info, "Frame key initialized: \(self.frameKey?.count ?? -1)")
        }
    }
    
    private func loadFrameKey(userID: String, sessionID: String?) async -> Data? {
        let publicKey = try? await client.senderKeyPublic(
            conversationID: conversationId,
            userID: userID,
            sessionID: sessionID,
        )
        // The first byte is key type
        return publicKey.map { Data($0.dropFirst()) }
    }
    
    private func updateDecryptorKeyCache(_ key: Data?, userID: String, sessionID: String) {
        let cacheKey = StreamId(userId: userID, sessionId: sessionID).rawValue
        cachedDecryptorKeys.withLock { cache in
            cache[cacheKey] = key
        }
    }
    
    private func isCurrentConnection(_ generation: UInt) -> Bool {
        !Task.isCancelled && state != .disconnecting && connectionGeneration == generation
    }
    
    private func cancelConnectionTasks() {
        connectionGeneration &+= 1
        connectTask?.cancel()
        connectTask = nil
        signalingTailTask?.cancel()
        signalingTailTask = nil
        for task in connectionTasks.values {
            task.cancel()
        }
        connectionTasks.removeAll()
    }
    
    private func enqueueSignalingStep(
        generation: UInt,
        operation: @escaping @MainActor () async -> Void,
    ) {
        let previous = signalingTailTask
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, self.isCurrentConnection(generation) else {
                return
            }
            await operation()
        }
        signalingTailTask = task
    }
    
    private func trackConnectionTask(_ operation: @escaping @MainActor () async -> Void) {
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            defer {
                self?.connectionTasks.removeValue(forKey: id)
            }
            await operation()
        }
        connectionTasks[id] = task
    }
    
    private func trackCallTask(_ operation: @escaping @MainActor () async -> Void) {
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            defer {
                self?.callTasks.removeValue(forKey: id)
            }
            await operation()
        }
        callTasks[id] = task
    }
    
    private func sendTerminalKrakenRequest(
        _ request: KrakenRequest,
        deadline: ContinuousClock.Instant,
    ) async {
        while !Task.isCancelled {
            let now = ContinuousClock.now
            guard now < deadline else {
                log(.warning, "Terminal request \(request.action.debugDescription) timed out")
                return
            }
            let remaining = now.duration(to: deadline)
            let timeout = min(remaining, krakenRPCTimeout)
            do {
                _ = try await client.sendKrakenRequest(request, timeout: timeout)
                return
            } catch {
                if MixinClientError.isLifecycleInterruption(error) {
                    return
                }
                if let apiError = extractAPIResponseError(from: error),
                   apiError == .unauthorized || Self.nonRetryableErrors.contains(apiError)
                {
                    return
                }
                let nextRemaining = ContinuousClock.now.duration(to: deadline)
                guard nextRemaining > .zero else {
                    return
                }
                do {
                    try await Task.sleep(for: min(terminalSignalRetryDelay, nextRemaining))
                } catch {
                    return
                }
            }
        }
    }
    
    private func requestKrakenSDP(
        _ request: KrakenRequest,
    ) async -> Result<(trackID: String, sdp: RTCSessionDescription), CallError> {
        log(.info, "Request \(request.action.debugDescription)")
        switch await sendKrakenRequestWithRetry(request) {
        case let .success(data):
            guard let publishResponse = KrakenPublishResponse.decode(from: data) else {
                log(.info, "Invalid KrakenPublishResponse: \(data.dataBase64)")
                return .failure(.invalidKrakenResponse)
            }
            if let sdpString = publishResponse.decodedSDP,
               let sdp = RTCSessionDescription(jsonString: sdpString)
            {
                return .success((publishResponse.trackID, sdp))
            } else {
                return .failure(.invalidJSEP)
            }
        case let .failure(error):
            return .failure(mapKrakenError(error))
        }
    }
    
    private func sendKrakenRequestWithRetry(
        _ request: KrakenRequest,
    ) async -> Result<BlazeMessageData, MixinClientError> {
        var attempt: UInt = 0
        while !Task.isCancelled && state != .disconnecting {
            do {
                let data = try await client.sendKrakenRequest(request, timeout: krakenRPCTimeout)
                return .success(data)
            } catch {
                if MixinClientError.isLifecycleInterruption(error) || state == .disconnecting {
                    return .failure(error)
                }
                if let apiError = extractAPIResponseError(from: error) {
                    if apiError == .unauthorized {
                        log(.info, "Got 401 when requesting: \(request.action.debugDescription)")
                        end(
                            reason: .failed,
                            by: .local,
                            sendSignal: false,
                            recordHistory: true,
                        )
                        return .failure(error)
                    }
                    if Self.nonRetryableErrors.contains(apiError) {
                        return .failure(error)
                    }
                }
                guard attempt < Self.maxNumberOfKrakenRetries else {
                    log(.info, "Giving up kraken request after \(attempt) retries: \(error)")
                    return .failure(error)
                }
                attempt += 1
                log(.info, "Got error: \(error), retry \(attempt)/\(Self.maxNumberOfKrakenRetries)")
                do {
                    try await Task.sleep(for: krakenRetryDelay)
                } catch {
                    return .failure(.lifecycleInterrupted)
                }
            }
        }
        return .failure(.lifecycleInterrupted)
    }
    
    private func extractAPIResponseError(from error: MixinClientError) -> APIResponseError? {
        switch error {
        case let .messaging(.webSocket(.response(apiError))):
            apiError
        case let .messaging(.http(.response(apiError))):
            apiError
        case let .http(.response(apiError)):
            apiError
        default:
            nil
        }
    }
    
    private func mapKrakenError(_ error: MixinClientError) -> CallError {
        guard let apiError = extractAPIResponseError(from: error) else {
            return .networkFailure
        }
        return switch apiError {
        case .roomFull:
            .roomFull
        case .peerNotFound:
            .peerNotFound
        case .peerClosed:
            .peerClosed
        case .trackNotFound:
            .trackNotFound
        case .invalidTransition:
            .invalidTransition
        default:
            .networkFailure
        }
    }
    
}
