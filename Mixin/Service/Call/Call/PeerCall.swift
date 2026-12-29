import Foundation
import CallKit
import WebRTC
import MixinClient

@MainActor
class PeerCall: Call {
    
    let remoteUserId: String
    let remoteUsername: String
    
    var remoteUser: UserItem?
    
    private var endCallCompletions: [() -> Void] = []
    private var isEnded = false
    
    override var cxHandle: CXHandle {
        CXHandle(type: .generic, value: remoteUserId)
    }
    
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
        logger.info(category: "PeerCall", message: "[\(uuidString)] End with reason: \(reason), side: \(side)")
        invalidateUnansweredTimer()
        rtcClient.close(permanently: true)
        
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
        let conversationID = self.conversationId
        let recipientID = self.remoteUserId
        let uuidString = self.uuidString
        let isOutgoing = self.isOutgoing
        let client = self.client
        let logger = self.logger
        
        Task { @MainActor in
            if side == .local && sendSignal {
                let signal = WebRTCSignalRequest(
                    messageID: UUID().uuidString.lowercased(),
                    conversationID: conversationID,
                    recipientID: recipientID,
                    category: category,
                    content: nil,
                    quoteMessageID: uuidString,
                )
                do {
                    try await client.enqueueWebRTCSignal(signal)
                } catch {
                    if !MixinClientError.isLifecycleInterruption(error) {
                        logger.error(category: "PeerCall", message: "[\(uuidString)] Failed to enqueue end signal: \(error)")
                    }
                }
            }
            if recordHistory {
                let draft = LocalCallHistoryDraft(
                    messageID: uuidString,
                    conversationID: conversationID,
                    userID: isOutgoing ? client.userID : recipientID,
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
                        logger.error(category: "PeerCall", message: "[\(uuidString)] Failed to record call history: \(error)")
                    }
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
        }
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
    
    func sendLocalCandidate(_ candidate: RTCIceCandidate) {
        guard let content = [candidate].jsonString else {
            logger.error(category: "PeerCall", message: "[\(uuidString)] Unable to serialize candidate: \(candidate)")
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
        let client = self.client
        let logger = self.logger
        let uuidString = self.uuidString
        Task {
            do {
                try await client.enqueueWebRTCSignal(signal)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    logger.error(category: "PeerCall", message: "[\(uuidString)] Failed to enqueue candidate: \(error)")
                }
            }
        }
    }
    
}
