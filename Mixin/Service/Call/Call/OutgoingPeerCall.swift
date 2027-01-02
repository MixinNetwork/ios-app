import Foundation
import WebRTC
import MixinClient

@MainActor
final class OutgoingPeerCall: PeerCall {
    
    private var restartTask: Task<Void, Never>?
    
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
    }
    
    override func connect() async throws {
        guard state == .outgoing else {
            throw CallError.invalidState(description: "connect with: \(state)")
        }
        scheduleUnansweredTimer()
        let sdp = try await rtcClient.offer(key: nil, restartIce: false)
        guard state == .outgoing else {
            throw CallError.invalidState(description: "connect cancelled")
        }
        let signal = WebRTCSignalRequest(
            messageID: uuidString,
            conversationID: conversationId,
            recipientID: remoteUserId,
            category: .webRTCAudioOffer,
            content: sdp,
            quoteMessageID: nil,
        )
        try await client.enqueueWebRTCSignal(signal)
    }
    
    override func willEnd() {
        restartTask?.cancel()
        restartTask = nil
    }
    
    override func didLoseConnection() {
        log(.info, "Restarting the call")
        restartTask?.cancel()
        restartTask = Task { @MainActor [weak self] in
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
                self.log(.error, "Failed to generate restarting offer: \(error)")
                self.fail()
            }
        }
    }
    
}

// MARK: - Transactions
extension OutgoingPeerCall {
    
    func takeRemoteAnswer(sdp: RTCSessionDescription) async throws {
        guard state == .outgoing || state == .restarting else {
            throw CallError.invalidState(description: "takeRemoteAnswer with: \(state)")
        }
        invalidateUnansweredTimer()
        try await rtcClient.setRemoteSDP(sdp)
        guard state != .disconnecting else {
            throw CallError.invalidState(description: "Call ended while setting remote answer")
        }
        if state == .outgoing {
            state = .connecting
        }
    }
    
}
