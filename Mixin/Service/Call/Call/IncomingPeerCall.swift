import Foundation
import WebRTC
import MixinClient

@MainActor
final class IncomingPeerCall: PeerCall {
    
    private var remoteSDP: RTCSessionDescription?
    private var answerContinuation: CheckedContinuation<Void, any Error>?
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
    
    override func connect() async throws {
        guard state == .incoming else {
            let description = "connect with: \(state)"
            log(.error, description)
            throw CallError.invalidState(description: description)
        }
        invalidateUnansweredTimer()
        state = .connecting
        if let sdp = remoteSDP {
            log(.info, "Remote SDP is saved before, start connecting now")
            startConnecting(with: sdp)
        } else {
            log(.info, "User has accepted this call, now waits for remote SDP")
        }
        try await withCheckedThrowingContinuation { continuation in
            self.answerContinuation = continuation
        }
    }
    
    override func willEnd() {
        connectTask?.cancel()
        connectTask = nil
        if let continuation = answerContinuation {
            log(.info, "Ended with answer callback awaiting")
            answerContinuation = nil
            continuation.resume(throwing: CallError.invalidState(description: "Already ended"))
        }
    }
    
    override func webRTCClientDidConnected(_ client: WebRTCClient) {
        super.webRTCClientDidConnected(client)
        if let continuation = answerContinuation {
            answerContinuation = nil
            continuation.resume()
        }
    }
    
}

// MARK: - Internal State Transactions
extension IncomingPeerCall {
    
    /// Saves the remote SDP and starts connecting asynchronously if already accepted or restarting,
    /// without blocking the caller on WebRTC connection completion.
    func takeRemoteSDP(_ sdp: RTCSessionDescription, isRestart: Bool) throws(CallError) {
        if isRestart {
            guard [.connecting, .connected, .restarting].contains(state) else {
                throw .invalidState(description: "takeRemoteSDP(restart) with: \(state)")
            }
            if state == .connected {
                state = .restarting
            }
            remoteSDP = sdp
            log(.info, "Received restart offer, reconnecting now")
            startConnecting(with: sdp)
            return
        }
        if state == .connected || state == .restarting {
            log(.info, "Ignore duplicate initial offer in state: \(state)")
            return
        }
        guard [.incoming, .connecting].contains(state) else {
            throw .invalidState(description: "takeRemoteSDP with: \(state)")
        }
        remoteSDP = sdp
        if state == .connecting {
            log(.info, "User has accepted this call, start connecting now")
            startConnecting(with: sdp)
        } else {
            log(.info, "Remote SDP is saved, now waits for user to accept")
            scheduleUnansweredTimer()
        }
    }
    
    private func startConnecting(with remoteSDP: RTCSessionDescription) {
        connectTask?.cancel()
        connectTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            let failure: (any Error)?
            do {
                do {
                    try await self.rtcClient.setRemoteSDP(remoteSDP)
                } catch {
                    self.log(.error, "Failed to set remote SDP: \(error)")
                    throw CallError.setRemoteSdp(error)
                }
                guard !Task.isCancelled, self.state != .disconnecting else {
                    return
                }
                let answerSDP: String
                do {
                    answerSDP = try await self.rtcClient.answer()
                } catch {
                    self.log(.error, "Failed to construct answer: \(error)")
                    throw error
                }
                guard !Task.isCancelled, self.state != .disconnecting else {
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
                    self.log(.error, "Failed to enqueue answer: \(error)")
                    throw error
                }
                self.log(.info, "Answer is sent")
                failure = nil
            } catch {
                failure = error
            }
            guard let failure, !Task.isCancelled, self.state != .disconnecting else {
                return
            }
            if let continuation = self.answerContinuation {
                self.answerContinuation = nil
                continuation.resume(throwing: failure)
            } else {
                self.fail()
            }
        }
    }
    
}
