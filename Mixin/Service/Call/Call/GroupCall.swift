import Foundation
import os
import CallKit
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
    
    let conversation: ConversationItem
    let conversationName: String
    let membersDataSource: GroupCallMembersDataSource
    
    private let retryInterval: Duration = .seconds(3)
    private let krakenRetryDelay: Duration = .seconds(2)
    private let krakenRPCTimeout: Duration = .seconds(10)
    private let speakingStatusPollingInterval: TimeInterval = 0.6
    private let membersManager: GroupCallMembersManager
    private let cachedDecryptorKeys = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])
    
    private var frameKey: Data?
    private var frameKeyInitTask: Task<Void, Never>?
    private var trackID: String?
    private var pendingInvitees: [UserItem] // Invite and clear after first connection
    private var pendingCandidates: [String] = [] // Plain JSON strings; KrakenRequest base64-encodes on wire
    private var endCallCompletions: [() -> Void] = []
    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private var isEnded = false
    
    private var inviters: [UserItem] {
        didSet {
            guard state == .incoming, !inviters.isEmpty else {
                return
            }
            localizedName = Self.localizedInvitationName(inviters: inviters)
        }
    }
    
    private weak var speakingTimer: Timer?
    
    override var cxHandle: CXHandle {
        CXHandle(type: .generic, value: conversationId)
    }
    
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
        logger.info(category: "GroupCall", message: "[\(uuidString)] Initialized with cid: \(conversation.conversationId)")
        initializeFrameKey()
    }
    
    override func end(
        reason: EndedReason,
        by side: EndedSide,
        sendSignal: Bool,
        recordHistory: Bool,
        completion: (() -> Void)?,
    ) {
        guard state != .disconnecting else {
            if isEnded {
                completion?()
            } else if let completion {
                endCallCompletions.append(completion)
            }
            return
        }
        state = .disconnecting
        logger.info(category: "GroupCall", message: "[\(uuidString)] End with reason: \(reason), side: \(side)")
        invalidateUnansweredTimer()
        endSpeakingStatusPolling()
        frameKeyInitTask?.cancel()
        frameKeyInitTask = nil
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()
        rtcClient.close(permanently: true)
        
        let currentTrackID = trackID
        let currentInviterIDs = inviters.map(\.userId)
        let conversationID = self.conversationId
        let uuid = self.uuid
        let client = self.client
        let logger = self.logger
        let timeout = self.krakenRPCTimeout
        
        Task { @MainActor in
            if side == .local && sendSignal {
                switch reason {
                case .declined:
                    for userID in currentInviterIDs {
                        let decline = KrakenRequest(
                            callUUID: uuid,
                            conversationID: conversationID,
                            trackID: currentTrackID,
                            action: .decline(recipientID: userID),
                        )
                        _ = try? await client.sendKrakenRequest(decline, timeout: timeout)
                    }
                case .cancelled:
                    if recordHistory {
                        let draft = LocalCallHistoryDraft(
                            messageID: UUID().uuidString.lowercased(),
                            conversationID: conversationID,
                            userID: client.userID,
                            category: .krakenCancel,
                            mediaDuration: nil,
                            status: .read,
                            quoteMessageID: nil,
                            createdAt: Date().rfc3339String(),
                            isDisappearing: false,
                        )
                        _ = try? await client.recordCallHistoryMessage(draft)
                    }
                    let cancel = KrakenRequest(
                        callUUID: uuid,
                        conversationID: conversationID,
                        trackID: currentTrackID,
                        action: .cancel,
                    )
                    _ = try? await client.sendKrakenRequest(cancel, timeout: timeout)
                default:
                    let end = KrakenRequest(
                        callUUID: uuid,
                        conversationID: conversationID,
                        trackID: currentTrackID,
                        action: .end,
                    )
                    _ = try? await client.sendKrakenRequest(end, timeout: timeout)
                }
            }
            
            self.isEnded = true
            self.emitEvent(.ended(reason: reason, side: side))
            let userInfo: [String: Any] = [
                Self.UserInfoKey.endedReason: reason,
                Self.UserInfoKey.endedSide: side,
            ]
            NotificationCenter.default.post(
                name: Self.didEndNotification,
                object: self,
                userInfo: userInfo,
            )
            
            let completions = self.endCallCompletions
            self.endCallCompletions = []
            for queuedCompletion in completions {
                queuedCompletion()
            }
            completion?()
            logger.info(category: "GroupCall", message: "[\(self.uuidString)] End completed")
        }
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
        trackTask { [weak self] in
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
                    completion: nil,
                )
            }
        } else {
            membersDataSource.reportStopInviting(with: userID)
            let draft = LocalCallHistoryDraft(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: userID,
                category: .krakenCancel,
                mediaDuration: nil,
                status: .read,
                quoteMessageID: nil,
                createdAt: createdAt,
                isDisappearing: false,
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
        trackTask { [weak self] in
            guard let self else {
                return
            }
            guard let trackID = self.trackID else {
                assertionFailure()
                return
            }
            let inCallMemberIDs = await self.membersManager.requestMemberIDs(forConversationWith: self.conversationId)
            guard !Task.isCancelled, self.state != .disconnecting else {
                return
            }
            let filteredMembers = members.filter { item in
                !inCallMemberIDs.contains(item.userId)
            }
            guard !filteredMembers.isEmpty else {
                return
            }
            let userIDs = filteredMembers.map(\.userId)
            self.logger.info(category: "GroupCall", message: "Inviting: \(filteredMembers.map(\.fullName))")
            self.membersDataSource.reportInviting(with: filteredMembers)
            self.trackTask { [weak self] in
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
        let draft = LocalCallHistoryDraft(
            messageID: UUID().uuidString.lowercased(),
            conversationID: conversationId,
            userID: userID,
            category: .krakenDecline,
            mediaDuration: nil,
            status: .read,
            quoteMessageID: nil,
            createdAt: createdAt,
            isDisappearing: false,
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
        trackTask { [weak self] in
            guard let self else {
                return
            }
            self.logger.info(
                category: "GroupCall",
                message: "[\(self.uuidString)] Updating sender key for uid: \(userID.isEmpty ? "(null)" : userID), sid: \(sessionID.isEmpty ? "(null)" : sessionID)",
            )
            if !userID.isEmpty, userID != self.client.userID {
                if !sessionID.isEmpty {
                    let frameKey = (try? await self.client.senderKeyPublic(
                        conversationID: self.conversationId,
                        userID: userID,
                        sessionID: sessionID,
                    ))?.dropFirst()
                    let keyData = frameKey.map(Data.init)
                    self.updateDecryptorKeyCache(keyData, userID: userID, sessionID: sessionID)
                    guard !Task.isCancelled, self.state != .disconnecting else {
                        return
                    }
                    self.rtcClient.setFrameDecryptorKey(keyData, forReceiverWith: userID, sessionID: sessionID) { [weak self] isTrackEnabled in
                        self?.membersDataSource.setMember(with: userID, isTrackDisabled: !isTrackEnabled)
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
                let rawKey = try? await self.client.senderKeyPublic(
                    conversationID: self.conversationId,
                    userID: self.client.userID,
                    sessionID: nil,
                )
                self.frameKey = rawKey.map { Data($0.dropFirst()) }
                if let key = self.frameKey {
                    self.rtcClient.setFrameEncryptorKey(key)
                } else {
                    self.logger.error(category: "GroupCall", message: "[\(self.uuidString)] SignalProtocol reports no sender key")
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
    
    func connect(isRestarting: Bool, completion: @escaping Call.Completion) {
        guard state != .disconnecting else {
            completion(CallError.invalidState(description: "Connecting a disconnecting group call"))
            return
        }
        state = isRestarting ? .restarting : .connecting
        invalidateUnansweredTimer()
        localizedName = conversationName
        membersDataSource.setMember(with: client.userID, isConnected: false)
        
        trackTask { [weak self] in
            guard let self else {
                completion(CallError.invalidState(description: "Call deallocated"))
                return
            }
            if let initTask = self.frameKeyInitTask {
                await initTask.value
            }
            guard !Task.isCancelled, self.state != .disconnecting else {
                completion(CallError.invalidState(description: "Cancelled before offer"))
                return
            }
            let sdp: String
            do {
                sdp = try await self.rtcClient.offer(key: self.frameKey, restartIce: isRestarting)
            } catch {
                self.logger.error(category: "GroupCall", message: "[\(self.uuidString)] Failed to make offer: \(error)")
                completion(error)
                return
            }
            guard !Task.isCancelled, self.state != .disconnecting else {
                completion(CallError.invalidState(description: "Cancelled after offer"))
                return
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
                    self.logger.warning(category: "GroupCall", message: "[\(self.uuidString)] Failed to publish: \(error)")
                    self.rebuild()
                    completion(nil)
                case .peerClosed:
                    self.rebuild()
                    completion(nil)
                default:
                    self.logger.error(category: "GroupCall", message: "[\(self.uuidString)] Failed to publish: \(error)")
                    completion(error)
                }
            case let .success((trackID, remoteSDP)):
                guard !Task.isCancelled, self.state != .disconnecting else {
                    completion(CallError.invalidState(description: "Disconnected after publish"))
                    return
                }
                self.logger.info(category: "GroupCall", message: "[\(self.uuidString)] Got track id from publish response")
                self.trackID = trackID
                do {
                    try await self.rtcClient.setRemoteSDP(remoteSDP)
                    completion(nil)
                    self.logger.info(category: "GroupCall", message: "[\(self.uuidString)] SDP from publish response is set")
                    self.subscribe(to: .myself)
                } catch {
                    self.logger.error(category: "GroupCall", message: "[\(self.uuidString)] Failed to set remote SDP: \(error)")
                    completion(error)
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
                    self.logger.info(category: "GroupCall", message: "[\(self.uuidString)] Request \(trickle.action.debugDescription)")
                    self.trackTask { [weak self] in
                        _ = await self?.sendKrakenRequestWithRetry(trickle)
                    }
                }
                let invitees = self.pendingInvitees
                self.pendingInvitees = []
                self.invite(members: invitees)
            }
        }
    }
    
    func subscribe(to subscription: Subscription) {
        trackTask { [weak self] in
            guard let self, self.state != .disconnecting else {
                return
            }
            if case let .user(userID) = subscription,
               let item = try? await self.client.users.fetchItem(id: userID)
            {
                let member = GroupCallMembersDataSource.Member(item: item, status: nil, isConnected: false)
                self.membersDataSource.addMember(member, onConflict: .discard)
            }
            guard !Task.isCancelled, self.state != .disconnecting else {
                return
            }
            guard (self.trackID != nil && self.state != .restarting) || subscription == .myself else {
                self.logger.warning(
                    category: "GroupCall",
                    message: "[\(self.uuidString)] Not subscribing: \(subscription), trackID: \(self.trackID ?? "(null)"), state: \(self.state)",
                )
                return
            }
            let subscribe = KrakenRequest(
                callUUID: self.uuid,
                conversationID: self.conversationId,
                trackID: self.trackID,
                action: .subscribe,
            )
            let targetUserID = subscription.userID(currentUserID: self.client.userID)
            switch await self.requestKrakenSDP(subscribe) {
            case let .success((_, sdp)) where sdp.type == .offer:
                do {
                    try await self.rtcClient.setRemoteSDP(sdp)
                    guard !Task.isCancelled, self.state != .disconnecting else {
                        return
                    }
                    self.logger.info(category: "GroupCall", message: "[\(self.uuidString)] SDP from subscribe response is set")
                    self.membersDataSource.setMember(with: targetUserID, isConnected: true)
                    self.answer(userID: targetUserID)
                } catch {
                    self.logger.error(category: "GroupCall", message: "[\(self.uuidString)] Failed to set sdp from subscribe response: \(error)")
                    try? await Task.sleep(for: self.retryInterval)
                    guard !Task.isCancelled, self.state != .disconnecting else {
                        return
                    }
                    self.subscribe(to: subscription)
                }
            case .success, .failure(.invalidJSEP):
                self.membersDataSource.setMember(with: targetUserID, isConnected: true)
                self.logger.info(category: "GroupCall", message: "[\(self.uuidString)] Subscribe responded with a non-offer sdp")
            case let .failure(error):
                switch error {
                case .invalidKrakenResponse:
                    self.logger.info(category: "GroupCall", message: "[\(self.uuidString)] Invalid subscribe response. Drop it")
                case .peerClosed, .invalidTransition:
                    self.logger.warning(category: "GroupCall", message: "[\(self.uuidString)] Subscribe responded with \(error)")
                    self.rebuild()
                case .peerNotFound, .trackNotFound:
                    self.logger.warning(category: "GroupCall", message: "[\(self.uuidString)] Subscribe responded with \(error)")
                default:
                    self.logger.info(category: "GroupCall", message: "[\(self.uuidString)] Subscribing result reports \(error)")
                    self.end(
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
    
    private func answer(userID: String) {
        trackTask { [weak self] in
            guard let self, self.state != .disconnecting else {
                return
            }
            do {
                let sdpJSON = try await self.rtcClient.answer()
                guard !Task.isCancelled, self.state != .disconnecting else {
                    return
                }
                let answer = KrakenRequest(
                    callUUID: self.uuid,
                    conversationID: self.conversationId,
                    trackID: self.trackID,
                    action: .answer(sdp: sdpJSON),
                )
                self.logger.info(category: "GroupCall", message: "[\(self.uuidString)] Request \(answer.action.debugDescription)")
                _ = await self.sendKrakenRequestWithRetry(answer)
            } catch {
                self.logger.info(category: "GroupCall", message: "[\(self.uuidString)] Failed to generate answer: \(error)")
                try? await Task.sleep(for: self.retryInterval)
                guard !Task.isCancelled, self.state != .disconnecting else {
                    return
                }
                self.answer(userID: userID)
            }
        }
    }
    
    // Group call is rebuilt when a request responds with 5002002 peerClosed.
    private func rebuild() {
        guard state != .disconnecting else {
            return
        }
        logger.error(category: "GroupCall", message: "[\(uuidString)] Rebuilding")
        state = .restarting
        rtcClient.close(permanently: false)
        trackID = nil
        pendingCandidates = []
        connect(isRestarting: false) { [weak self] error in
            guard let self, let error, self.state != .disconnecting else {
                return
            }
            self.logger.error(category: "GroupCall", message: "[\(self.uuidString)] Failed to rebuild call: \(error)")
            self.rebuild()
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
            logger.info(category: "GroupCall", message: "[\(uuidString)] Request \(trickle.action.debugDescription)")
            trackTask { [weak self] in
                _ = await self?.sendKrakenRequestWithRetry(trickle)
            }
        } else {
            pendingCandidates.append(json)
        }
    }
    
    func webRTCClientDidConnected(_ client: WebRTCClient) {
        guard state != .disconnecting else {
            logger.info(category: "GroupCall", message: "[\(uuidString)] WebRTCClient reports connected on disconnecting state. Ignore it")
            return
        }
        membersDataSource.setMember(with: self.client.userID, isConnected: true)
        if connectedDate == nil {
            connectedDate = Date()
        }
        state = .connected
    }
    
    func webRTCClientDidDisconnected(_ client: WebRTCClient) {
        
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
        logger.info(category: "GroupCall", message: "[\(uuidString)] ICE connection state: \(stateDescription)")
        guard state == .connected, newState == .failed else {
            return
        }
        logger.warning(category: "GroupCall", message: "[\(uuidString)] Restarting call because ICE connection failed")
        state = .restarting
        connect(isRestarting: true) { [weak self] error in
            guard let self, let error, self.state != .disconnecting else {
                return
            }
            self.logger.error(category: "GroupCall", message: "[\(self.uuidString)] Failed to restart: \(error)")
            self.rebuild()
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
        membersDataSource.setMember(with: streamID.userId, isTrackDisabled: needsDecryptorKey)
        guard needsDecryptorKey else {
            return
        }
        trackTask { [weak self] in
            guard let self, self.state != .disconnecting else {
                return
            }
            let rawKey = try? await self.client.senderKeyPublic(
                conversationID: self.conversationId,
                userID: streamID.userId,
                sessionID: streamID.sessionId,
            )
            let frameKey = rawKey.map { Data($0.dropFirst()) }
            self.updateDecryptorKeyCache(frameKey, userID: streamID.userId, sessionID: streamID.sessionId)
            guard !Task.isCancelled, self.state != .disconnecting else {
                return
            }
            if let frameKey {
                self.rtcClient.setFrameDecryptorKey(
                    frameKey,
                    forReceiverWith: streamID.userId,
                    sessionID: streamID.sessionId,
                ) { [weak self] isTrackEnabled in
                    self?.membersDataSource.setMember(with: streamID.userId, isTrackDisabled: !isTrackEnabled)
                }
            } else {
                self.logger.warning(category: "GroupCall", message: "[\(self.uuidString)] Request resend key for track disabled stream: \(streamID)")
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
        logger.info(category: "GroupCall", message: "[\(uuidString)] Initializing frame key")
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
            let rawKey = try? await self.client.senderKeyPublic(
                conversationID: self.conversationId,
                userID: self.client.userID,
                sessionID: nil,
            )
            self.frameKey = rawKey.map { Data($0.dropFirst()) }
            self.logger.info(category: "GroupCall", message: "[\(self.uuidString)] Frame key initialized: \(self.frameKey?.count ?? -1)")
        }
    }
    
    private func updateDecryptorKeyCache(_ key: Data?, userID: String, sessionID: String) {
        let cacheKey = StreamId(userId: userID, sessionId: sessionID).rawValue
        cachedDecryptorKeys.withLock { cache in
            cache[cacheKey] = key
        }
    }
    
    private func trackTask(_ operation: @escaping @MainActor () async -> Void) {
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            defer {
                self?.activeTasks.removeValue(forKey: id)
            }
            await operation()
        }
        activeTasks[id] = task
    }
    
    private func requestKrakenSDP(
        _ request: KrakenRequest,
    ) async -> Result<(trackID: String, sdp: RTCSessionDescription), CallError> {
        logger.info(category: "GroupCall", message: "[\(uuidString)] Request \(request.action.debugDescription)")
        switch await sendKrakenRequestWithRetry(request) {
        case let .success(data):
            guard let publishResponse = KrakenPublishResponse.decode(from: data) else {
                logger.info(category: "GroupCall", message: "[\(uuidString)] Invalid KrakenPublishResponse: \(data.dataBase64)")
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
                        logger.info(category: "GroupCall", message: "Got 401 when requesting: \(request.action.debugDescription)")
                        end(
                            reason: .failed,
                            by: .local,
                            sendSignal: false,
                            recordHistory: true,
                            completion: nil,
                        )
                        return .failure(error)
                    }
                    if [
                        APIResponseError.peerNotFound,
                        APIResponseError.peerClosed,
                        APIResponseError.trackNotFound,
                        APIResponseError.roomFull,
                        APIResponseError.invalidTransition,
                    ].contains(apiError) {
                        return .failure(error)
                    }
                }
                guard attempt < Self.maxNumberOfKrakenRetries else {
                    logger.info(category: "GroupCall", message: "Giving up kraken request after \(attempt) retries: \(error)")
                    return .failure(error)
                }
                attempt += 1
                logger.info(category: "GroupCall", message: "Got error: \(error), retry \(attempt)/\(Self.maxNumberOfKrakenRetries)")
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
