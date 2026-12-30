import Foundation
import WebRTC
import MixinClient

@MainActor
class PeerCall: Call, WebRTCClientDelegate {
    
    let remoteUserId: String
    let remoteUsername: String
    
    var remoteUser: UserItem?
    
    init(
        uuid: UUID,
        client: MixinClient,
        remoteUserID: String,
        remoteUsername: String,
        isOutgoing: Bool,
        state: State,
    ) {
        self.remoteUserId = remoteUserID
        self.remoteUsername = remoteUsername
        let conversationID = UUID.uniqueObjectIDString(sorting: [client.userID, remoteUserID])
        super.init(
            uuid: uuid,
            conversationID: conversationID,
            client: client,
            isOutgoing: isOutgoing,
            state: state,
            localizedName: remoteUsername,
        )
        rtcClient.setDelegate(self)
    }
    
    override func performEnd(
        reason: EndedReason,
        by side: EndedSide,
        sendSignal: Bool,
        recordHistory: Bool,
    ) async {
        let category: MessageCategory
        let markLocalMessageRead: Bool
        switch reason {
        case .busy:
            category = .webRTCAudioBusy
            switch side {
            case .local:
                markLocalMessageRead = false
            case .remote:
                markLocalMessageRead = true
            }
        case .declined:
            category = .webRTCAudioDecline
            markLocalMessageRead = false
        case .cancelled:
            category = .webRTCAudioCancel
            switch side {
            case .local:
                markLocalMessageRead = true
            case .remote:
                markLocalMessageRead = false
            }
        case .ended:
            category = .webRTCAudioEnd
            markLocalMessageRead = true
        case .failed:
            category = .webRTCAudioFailed
            markLocalMessageRead = false
        }
        
        let timeIntervalSinceNow = connectedDate?.timeIntervalSinceNow ?? 0
        let duration = Int64(abs(timeIntervalSinceNow * millisecondsPerSecond))
        let status: MessageStatus = markLocalMessageRead ? .read : .delivered
        
        if side == .local && sendSignal {
            let signal = WebRTCSignalRequest(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                recipientID: remoteUserId,
                category: category,
                content: nil,
                quoteMessageID: uuidString,
            )
            do {
                try await client.enqueueWebRTCSignal(signal)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    log(.error, "Failed to enqueue end signal: \(error)")
                }
            }
        }
        if recordHistory {
            let draft = LocalCallHistoryDraft(
                messageID: uuidString,
                conversationID: conversationId,
                userID: isOutgoing ? client.userID : remoteUserId,
                category: category,
                mediaDuration: duration,
                status: status,
                quoteMessageID: nil,
                createdAt: nil,
                isDisappearing: true,
            )
            do {
                try await client.recordCallHistoryMessage(draft)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    log(.error, "Failed to record call history: \(error)")
                }
            }
        }
    }
    
    /// Called after `state` becomes `.restarting` because of an ICE connection failure.
    func didLoseConnection() {
        
    }
    
    // MARK: - WebRTCClientDelegate
    
    func webRTCClient(_ client: WebRTCClient, didGenerateLocalCandidate candidate: RTCIceCandidate) {
        guard let content = [candidate].jsonString else {
            log(.error, "Unable to serialize candidate: \(candidate)")
            return
        }
        let signal = WebRTCSignalRequest(
            messageID: UUID().uuidString.lowercased(),
            conversationID: conversationId,
            recipientID: remoteUserId,
            category: .webRTCICECandidate,
            content: content,
            quoteMessageID: uuidString,
        )
        Task {
            do {
                try await self.client.enqueueWebRTCSignal(signal)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    self.log(.error, "Failed to enqueue candidate: \(error)")
                }
            }
        }
    }
    
    func webRTCClientDidConnected(_ client: WebRTCClient) {
        guard state != .disconnecting else {
            log(.info, "WebRTCClient reports connected on disconnecting state. Ignore it")
            return
        }
        if connectedDate == nil {
            connectedDate = Date()
        }
        state = .connected
    }
    
    func webRTCClient(_ client: WebRTCClient, didChangeIceConnectionStateTo newState: RTCIceConnectionState) {
        guard newState == .failed else {
            return
        }
        log(.warning, "WebRTC client reports ICE connection failed")
        guard state == .connected else {
            return
        }
        state = .restarting
        didLoseConnection()
    }
    
    nonisolated func webRTCClient(_ client: WebRTCClient, cachedSenderPublicKeyForUserWith userID: String, sessionID: String) -> Data? {
        nil
    }
    
    func webRTCClient(_ client: WebRTCClient, didAddReceiverWith streamID: StreamId, needsDecryptorKey: Bool) {
        
    }
    
}

// MARK: - ICE Candidates
extension PeerCall {
    
    func addRemoteCandidates(_ candidates: [RTCIceCandidate]) {
        assert(!candidates.isEmpty, "Check emptiness before adding")
        for candidate in candidates {
            rtcClient.addRemoteCandidate(candidate)
        }
    }
    
}
