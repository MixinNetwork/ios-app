import Foundation
import WebRTC
import MixinClient

@MainActor
final class OutgoingPeerCall: PeerCall {
    
    private var offerTask: Task<Void, Never>?
    
    init(
        uuid: UUID,
        client: MixinClient,
        remoteUser: UserItem,
    ) {
        super.init(
            uuid: uuid,
            client: client,
            remoteUserID: remoteUser.userId,
            remoteUsername: remoteUser.fullName,
            isOutgoing: true,
            state: .outgoing,
        )
        self.remoteUser = remoteUser
        rtcClient.setDelegate(self)
    }
    
    override func end(
        reason: EndedReason,
        by side: EndedSide,
        sendSignal: Bool,
        recordHistory: Bool,
        completion: (() -> Void)?,
    ) {
        offerTask?.cancel()
        offerTask = nil
        super.end(
            reason: reason,
            by: side,
            sendSignal: sendSignal,
            recordHistory: recordHistory,
            completion: completion,
        )
    }
    
}

// MARK: - WebRTCClientDelegate
extension OutgoingPeerCall: WebRTCClientDelegate {
    
    func webRTCClient(_ client: WebRTCClient, didGenerateLocalCandidate candidate: RTCIceCandidate) {
        sendLocalCandidate(candidate)
    }
    
    func webRTCClientDidConnected(_ client: WebRTCClient) {
        guard state != .disconnecting else {
            return
        }
        if connectedDate == nil {
            connectedDate = Date()
        }
        state = .connected
    }
    
    func webRTCClientDidDisconnected(_ client: WebRTCClient) {
        
    }
    
    func webRTCClient(_ client: WebRTCClient, didChangeIceConnectionStateTo newState: RTCIceConnectionState) {
        guard newState == .failed else {
            return
        }
        logger.warning(category: "OutgoingPeerCall", message: "[\(uuidString)] WebRTC client reports ICE connection failed")
        guard state == .connected else {
            return
        }
        state = .restarting
        logger.info(category: "PeerCall", message: "[\(uuidString)] Restarting the call")
        offerTask?.cancel()
        offerTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            do {
                let sdp = try await self.rtcClient.offer(key: nil, restartIce: true)
                guard !Task.isCancelled, self.state != .disconnecting else {
                    return
                }
                let signal = WebRTCSignalRequest(
                    messageID: UUID().uuidString.lowercased(),
                    conversationID: self.conversationId,
                    recipientID: self.remoteUserId,
                    category: .webRTCAudioOffer,
                    content: sdp,
                    quoteMessageID: self.uuidString,
                )
                try await self.client.enqueueWebRTCSignal(signal)
            } catch {
                guard !Task.isCancelled, self.state != .disconnecting else {
                    return
                }
                self.logger.error(category: "PeerCall", message: "[\(self.uuidString)] Failed to generate restarting offer: \(error)")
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
    
    nonisolated func webRTCClient(_ client: WebRTCClient, cachedSenderPublicKeyForUserWith userID: String, sessionID: String) -> Data? {
        nil
    }
    
    func webRTCClient(_ client: WebRTCClient, didAddReceiverWith streamID: StreamId, needsDecryptorKey: Bool) {
        
    }
    
}

// MARK: - Transactions
extension OutgoingPeerCall {
    
    func sendOffer(completion: @escaping Call.Completion) {
        guard state == .outgoing else {
            completion(CallError.invalidState(description: "sendOffer with: \(state)"))
            return
        }
        offerTask?.cancel()
        offerTask = Task { @MainActor [weak self] in
            guard let self else {
                completion(CallError.invalidState(description: "Call deallocated"))
                return
            }
            let resolvedUser: UserItem?
            if let remoteUser = self.remoteUser {
                resolvedUser = remoteUser
            } else {
                resolvedUser = try? await self.client.users.fetchItem(id: self.remoteUserId)
                self.remoteUser = resolvedUser
            }
            guard resolvedUser != nil else {
                completion(CallError.missingUser(userId: self.remoteUserId))
                return
            }
            guard !Task.isCancelled, self.state == .outgoing else {
                completion(CallError.invalidState(description: "sendOffer cancelled"))
                return
            }
            self.scheduleUnansweredTimer()
            do {
                let sdp = try await self.rtcClient.offer(key: nil, restartIce: false)
                guard !Task.isCancelled, self.state == .outgoing else {
                    completion(CallError.invalidState(description: "sendOffer cancelled"))
                    return
                }
                let signal = WebRTCSignalRequest(
                    messageID: self.uuidString,
                    conversationID: self.conversationId,
                    recipientID: self.remoteUserId,
                    category: .webRTCAudioOffer,
                    content: sdp,
                    quoteMessageID: nil,
                )
                try await self.client.enqueueWebRTCSignal(signal)
                completion(nil)
            } catch {
                completion(error)
            }
        }
    }
    
    func takeRemoteAnswer(sdp: RTCSessionDescription, completion: @escaping Call.Completion) {
        guard state == .outgoing else {
            completion(CallError.invalidState(description: "takeRemoteAnswer with: \(state)"))
            return
        }
        invalidateUnansweredTimer()
        Task { @MainActor [weak self] in
            guard let self else {
                completion(CallError.invalidState(description: "Call deallocated"))
                return
            }
            do {
                try await self.rtcClient.setRemoteSDP(sdp)
                guard self.state == .outgoing else {
                    completion(CallError.invalidState(description: "Call state changed while setting remote answer"))
                    return
                }
                self.state = .connecting
                completion(nil)
            } catch {
                completion(error)
            }
        }
    }
    
}
