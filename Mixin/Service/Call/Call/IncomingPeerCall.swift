import Foundation
import WebRTC
import MixinClient

@MainActor
final class IncomingPeerCall: PeerCall {
    
    private var isUserAccepted = false
    private var remoteSDP: RTCSessionDescription?
    private var answerCompletion: Call.Completion?
    private var connectTask: Task<Void, Never>?
    
    init(
        uuid: UUID,
        client: MixinClient,
        remoteUserID: String,
        remoteUsername: String,
    ) {
        super.init(
            uuid: uuid,
            client: client,
            remoteUserID: remoteUserID,
            remoteUsername: remoteUsername,
            isOutgoing: false,
            state: .incoming,
        )
        rtcClient.setDelegate(self)
    }
    
    convenience init(
        uuid: UUID,
        client: MixinClient,
        remoteUser: UserItem,
    ) {
        self.init(
            uuid: uuid,
            client: client,
            remoteUserID: remoteUser.userId,
            remoteUsername: remoteUser.fullName,
        )
        self.remoteUser = remoteUser
    }
    
    override func end(
        reason: EndedReason,
        by side: EndedSide,
        sendSignal: Bool,
        recordHistory: Bool,
        completion: (() -> Void)?,
    ) {
        connectTask?.cancel()
        connectTask = nil
        super.end(
            reason: reason,
            by: side,
            sendSignal: sendSignal,
            recordHistory: recordHistory,
        ) { [weak self] in
            if let self, let pendingAnswer = self.answerCompletion {
                self.logger.info(category: "IncomingPeerCall", message: "[\(self.uuidString)] Ended with answer callback awaiting")
                self.answerCompletion = nil
                pendingAnswer(CallError.invalidState(description: "Already ended"))
            }
            completion?()
        }
    }
    
}

// MARK: - WebRTCClientDelegate
extension IncomingPeerCall: WebRTCClientDelegate {
    
    func webRTCClient(_ client: WebRTCClient, didGenerateLocalCandidate candidate: RTCIceCandidate) {
        sendLocalCandidate(candidate)
    }
    
    func webRTCClientDidConnected(_ client: WebRTCClient) {
        guard state != .disconnecting else {
            logger.info(category: "IncomingPeerCall", message: "[\(uuidString)] WebRTCClient reports connected on disconnecting state. Ignore it")
            return
        }
        if connectedDate == nil {
            connectedDate = Date()
        }
        state = .connected
        if let completion = answerCompletion {
            answerCompletion = nil
            completion(nil)
        }
    }
    
    func webRTCClientDidDisconnected(_ client: WebRTCClient) {
        
    }
    
    func webRTCClient(_ client: WebRTCClient, didChangeIceConnectionStateTo newState: RTCIceConnectionState) {
        guard newState == .failed else {
            return
        }
        logger.warning(category: "IncomingPeerCall", message: "[\(uuidString)] WebRTC client reports ICE connection failed")
        guard state == .connected else {
            return
        }
        state = .restarting
    }
    
    nonisolated func webRTCClient(_ client: WebRTCClient, cachedSenderPublicKeyForUserWith userID: String, sessionID: String) -> Data? {
        nil
    }
    
    func webRTCClient(_ client: WebRTCClient, didAddReceiverWith streamID: StreamId, needsDecryptorKey: Bool) {
        
    }
    
}

// MARK: - Internal State Transactions
extension IncomingPeerCall {
    
    func takeRemoteSDP(_ sdp: RTCSessionDescription, completion: @escaping Call.Completion) {
        guard [.incoming, .connecting, .restarting].contains(state) else {
            completion(CallError.invalidState(description: "takeRemoteSDP with: \(state)"))
            return
        }
        remoteSDP = sdp
        if isUserAccepted || state == .restarting {
            logger.info(category: "IncomingPeerCall", message: "[\(uuidString)] User has accepted this call, start connecting now")
            connect(with: sdp, completion: completion)
        } else {
            logger.info(category: "IncomingPeerCall", message: "[\(uuidString)] Remote SDP is saved, now waits for user to accept")
            scheduleUnansweredTimer()
            completion(nil)
        }
    }
    
    func requestAnswer(completion: @escaping Call.Completion) {
        guard state == .incoming else {
            let description = "requestAnswer with: \(state)"
            logger.error(category: "IncomingPeerCall", message: "[\(uuidString)] \(description)")
            completion(CallError.invalidState(description: description))
            return
        }
        invalidateUnansweredTimer()
        state = .connecting
        isUserAccepted = true
        if let sdp = remoteSDP {
            logger.info(category: "IncomingPeerCall", message: "[\(uuidString)] Remote SDP is saved before, start connecting now")
            connect(with: sdp, completion: completion)
        } else {
            logger.info(category: "IncomingPeerCall", message: "[\(uuidString)] User has accepted this call, now waits for remote SDP")
            answerCompletion = completion
        }
    }
    
    private func connect(with remoteSDP: RTCSessionDescription, completion: @escaping Call.Completion) {
        connectTask?.cancel()
        connectTask = Task { @MainActor [weak self] in
            guard let self else {
                completion(CallError.invalidState(description: "Call deallocated"))
                return
            }
            do {
                try await self.rtcClient.setRemoteSDP(remoteSDP)
            } catch {
                self.logger.error(category: "IncomingPeerCall", message: "[\(self.uuidString)] Failed to set remote SDP: \(error)")
                completion(CallError.setRemoteSdp(error))
                return
            }
            guard !Task.isCancelled, self.state != .disconnecting else {
                completion(CallError.invalidState(description: "Answering to a disconnecting call"))
                return
            }
            let answerSDP: String
            do {
                answerSDP = try await self.rtcClient.answer()
            } catch {
                self.logger.error(category: "IncomingPeerCall", message: "[\(self.uuidString)] Failed to construct answer: \(error)")
                completion(error)
                return
            }
            guard !Task.isCancelled, self.state != .disconnecting else {
                completion(CallError.invalidState(description: "Answering to a disconnecting call"))
                return
            }
            let signal = WebRTCSignalRequest(
                messageID: UUID().uuidString.lowercased(),
                conversationID: self.conversationId,
                recipientID: self.remoteUserId,
                category: .webRTCAudioAnswer,
                content: answerSDP,
                quoteMessageID: self.uuidString,
            )
            do {
                try await self.client.enqueueWebRTCSignal(signal)
            } catch {
                self.logger.error(category: "IncomingPeerCall", message: "[\(self.uuidString)] Failed to enqueue answer: \(error)")
                completion(error)
                return
            }
            self.logger.info(category: "IncomingPeerCall", message: "[\(self.uuidString)] Answer is sent")
            if self.state == .connected {
                completion(nil)
            } else if let existing = self.answerCompletion {
                self.answerCompletion = { error in
                    existing(error)
                    completion(error)
                }
            } else {
                self.answerCompletion = completion
            }
        }
    }
    
}
