import Foundation
import os
import MixinClient

enum CallKey: Hashable, Sendable {
    case peer(UUID)
    case group(conversationID: String)
}

enum CallAudioOutput: Equatable, Sendable {
    case builtInReceiver
    case builtInSpeaker
    case other
}

enum VoIPTokenState: Equatable, Sendable {
    case unknown
    case token(String)
    case remove
}

enum VoIPPushPayload: Equatable, Sendable {
    
    case peer(uuid: UUID, userID: String, fullName: String)
    case group(callUUID: UUID, conversationID: String, inviterID: String, name: String)
    
    var callUUID: UUID {
        switch self {
        case let .peer(uuid, _, _):
            uuid
        case let .group(callUUID, _, _, _):
            callUUID
        }
    }
    
    var key: CallKey {
        switch self {
        case let .peer(uuid, _, _):
            .peer(uuid)
        case let .group(_, conversationID, _, _):
            .group(conversationID: conversationID)
        }
    }
    
    var remoteHandleValue: String {
        switch self {
        case let .peer(_, userID, _):
            userID
        case let .group(_, conversationID, _, _):
            conversationID
        }
    }
    
    var localizedCallerName: String {
        switch self {
        case let .peer(_, _, fullName):
            fullName
        case let .group(_, _, _, name):
            name
        }
    }
    
}

struct CallDisplayMetadata: Equatable, Sendable {
    let handleValue: String
    let localizedName: String
    let isGroup: Bool
}

enum IncomingClaimResult: Equatable, Sendable {
    case reserved(UUID)
    case alreadyAdopted(UUID)
    case alreadyHandled
}

enum VoIPAdoptionResult: Equatable, Sendable {
    case adopted
    case alreadyHandled
    case failed
}

final class ActionResponder: Sendable {
    
    private let completion: @Sendable (Bool) -> Void
    private let completed = OSAllocatedUnfairLock<Bool>(initialState: false)
    
    init(completion: @escaping @Sendable (Bool) -> Void) {
        self.completion = completion
    }
    
    deinit {
        finish(succeeded: false)
    }
    
    func fulfill() {
        finish(succeeded: true)
    }
    
    func fail() {
        finish(succeeded: false)
    }
    
    private func finish(succeeded: Bool) {
        let shouldInvoke = completed.withLock { isCompleted in
            guard !isCompleted else {
                return false
            }
            isCompleted = true
            return true
        }
        if shouldInvoke {
            completion(succeeded)
        }
    }
    
}

enum CallSystemEvent: Sendable {
    case voipTokenChanged(VoIPTokenState)
    case performStart(id: UUID, responder: ActionResponder)
    case performAnswer(id: UUID, responder: ActionResponder)
    case performEnd(id: UUID, responder: ActionResponder)
    case performSetMuted(id: UUID, isMuted: Bool, responder: ActionResponder)
    case audioSessionActivated
    case audioOutputChanged(CallAudioOutput)
    case systemReset
}

protocol CallSystemInterface: AnyObject, Sendable {
    
    @MainActor
    func attach(service: CallService) -> (
        events: AsyncStream<CallSystemEvent>,
        voipTokenState: VoIPTokenState,
        audioOutput: CallAudioOutput,
    )
    func detach(service: CallService) async
    
    func registerPushKitIfAvailable() async
    func acquireCallKeepAlive(id: UUID) -> ProcessKeepAliveToken?
    
    /// Suspends (cancellably) while a VoIP push of `key` is being adopted.
    /// - Returns: Whether a push has been waited for, and its call was adopted or has already ended.
    func waitForPendingAdoption(key: CallKey) async -> Bool
    
    /// Waits for the push of `key` like `waitForPendingAdoption(key:)`, then reserves a UUID for the
    /// incoming call if no push has taken care of it. A reserved call must be given back with
    /// `reportCallEnded(id:reason:side:)`.
    func claimIncomingCall(
        key: CallKey,
        metadata: CallDisplayMetadata,
    ) async -> IncomingClaimResult
    
    /// Reports a reserved incoming call to CallKit (or activates in-app ringing when CallKit is unavailable).
    /// Returns `true` when the caller should present the in-app incoming call UI immediately (non-CallKit mode).
    func reportIncomingCall(
        id: UUID,
        metadata: CallDisplayMetadata,
    ) async throws(CallError) -> Bool
    
    func requestStartCall(
        id: UUID,
        key: CallKey,
        metadata: CallDisplayMetadata,
    ) async throws(CallError)
    
    func requestAnswerCall(id: UUID) async throws(CallError)
    func requestEndCall(id: UUID) async throws(CallError)
    func requestSetMuted(id: UUID, isMuted: Bool) async throws(CallError)
    
    func updateCall(id: UUID, localizedName: String) async
    func reportOutgoingConnecting(id: UUID) async
    func reportOutgoingConnected(id: UUID) async
    func reportCallEnded(
        id: UUID,
        reason: Call.EndedReason,
        side: Call.EndedSide,
    ) async
    
    func activateAudioSession() async
    func playOutgoingRingtone() async
    func stopRingtone() async
    func vibrateOnce() async
    func setAudioOutput(_ output: CallAudioOutput) async
    func deactivateAudioIfIdle() async
    
    func isWebRTCLogEnabled() async -> Bool
    func setWebRTCLogEnabled(_ enabled: Bool, directory: URL) async
    
}
