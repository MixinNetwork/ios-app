import Foundation
import AVFoundation
import CallKit
import PushKit
import WebRTC
import MixinClient

@MainActor
final class CallHost: NSObject {
    
    // For test purposes
    static let isCallKitForbidden = false
    
    enum VoIPTokenState: Equatable, Sendable {
        case unknown
        case token(String)
        case remove
    }
    
    enum IncomingVoIPPayload: Equatable, Sendable {
        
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
    
    enum BufferedCallKitAction {
        case answer(CXAnswerCallAction)
        case setMuted(CXSetMutedCallAction)
    }
    
    private struct PendingPush {
        let payload: IncomingVoIPPayload
        let voipPushToken: ProcessKeepAliveToken?
        let activeCallToken: ProcessKeepAliveToken?
        var validationTask: Task<Void, Never>?
        var bufferedActions: [BufferedCallKitAction] = []
        var isCancelledByEnd = false
    }
    
    /// Lasts from the arrival of a push until its call is stored in `CallService`, or it's given up.
    private struct PushResolution {
        let payload: IncomingVoIPPayload
        var waiters: [CheckedContinuation<Bool, Never>] = []
    }
    
    let provider: CXProvider
    
    private(set) var voipTokenState: VoIPTokenState = .unknown
    
    var isCallKitAvailable: Bool {
        !Self.isCallKitForbidden && AVAudioSession.sharedInstance().recordPermission == .granted
    }
    
    private unowned let sessionHost: AppSessionHost
    
    private weak var activeService: CallService?
    
    private var pushRegistry: PKPushRegistry?
    private var pendingPushes: [UUID: PendingPush] = [:]
    private var pushResolutions: [UUID: PushResolution] = [:]
    
    init(sessionHost: AppSessionHost) {
        let config = CXProviderConfiguration()
        config.ringtoneSound = R.file.callCaf.filename
        config.iconTemplateImageData = R.image.call.ic_mixin()?.pngData()
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportsVideo = false
        config.supportedHandleTypes = [.generic]
        config.includesCallsInRecents = false
        self.provider = CXProvider(configuration: config)
        self.sessionHost = sessionHost
        super.init()
        provider.setDelegate(self, queue: .main)
    }
    
    func registerPushKitIfAvailable() {
        guard isCallKitAvailable else {
            updateVoIPTokenState(.remove)
            return
        }
        if pushRegistry == nil {
            let registry = PKPushRegistry(queue: .main)
            registry.desiredPushTypes = [.voIP]
            registry.delegate = self
            pushRegistry = registry
        }
        if let token = pushRegistry?.pushToken(for: .voIP)?.hexEncodedString() {
            updateVoIPTokenState(.token(token))
        }
    }
    
    func attach(service: CallService) {
        activeService = service
        if voipTokenState != .unknown {
            service.handleVoIPTokenStateChange(voipTokenState)
        }
    }
    
    func detach(service: CallService) {
        guard activeService === service else {
            return
        }
        activeService = nil
        let pendingUUIDs = Array(pendingPushes.keys)
        for uuid in pendingUUIDs {
            failPendingPush(uuid: uuid, reason: .failed)
        }
    }
    
    /// The same call may be delivered with both PushKit and WebSocket. Wait for the push before handling
    /// the one from WebSocket, otherwise the call is created twice.
    /// - Returns: Whether a push has been waited for, and its call was adopted or declined.
    func waitForPendingPush(
        where matches: (IncomingVoIPPayload) -> Bool,
    ) async -> Bool {
        var isHandled = false
        while let uuid = pushResolutions.first(where: { matches($0.value.payload) })?.key {
            let result = await withCheckedContinuation { continuation in
                pushResolutions[uuid]?.waiters.append(continuation)
            }
            isHandled = isHandled || result
        }
        return isHandled
    }
    
    func acquireKeepAlive(_ reason: ProcessKeepAliveReason) -> ProcessKeepAliveToken? {
        sessionHost.acquireKeepAlive(reason)
    }
    
    func reportImmediateFailureCall(completion: @escaping () -> Void) {
        let uuid = UUID()
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: "")
        update.localizedCallerName = ""
        provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
            Task { @MainActor in
                if error == nil {
                    self?.provider.reportCall(with: uuid, endedAt: nil, reason: .failed)
                }
                completion()
            }
        }
    }
    
    private func updateVoIPTokenState(_ state: VoIPTokenState) {
        voipTokenState = state
        activeService?.handleVoIPTokenStateChange(state)
    }
    
    private func resolvePendingPush(uuid: UUID) async {
        let log = sessionHost.logs.call
        guard let lockManager = sessionHost.lockManager else {
            log.info(category: "CallHost", message: "No lock manager for VoIP push \(uuid); failing call")
            failPendingPush(uuid: uuid, reason: .failed)
            return
        }
        do {
            try await lockManager.waitUntilHeld(timeout: .seconds(5))
            let client = try await sessionHost.ensureSignedInClient()
            let isReady = try await sessionHost.isMessagingReady(for: client)
            guard isReady,
                  let session = sessionHost.signedInSession,
                  session.client === client
            else {
                client.logs.call.info(category: "CallHost", message: "Messaging not ready for VoIP push \(uuid); failing call")
                failPendingPush(uuid: uuid, reason: .failed)
                return
            }
            guard let pending = pendingPushes.removeValue(forKey: uuid) else {
                return
            }
            defer {
                pending.voipPushToken?.release()
            }
            await session.calls.adoptIncomingVoIPCall(
                payload: pending.payload,
                activeCallToken: pending.activeCallToken,
                bufferedActions: pending.bufferedActions,
                isCancelledByEnd: pending.isCancelledByEnd,
            )
            finishPushResolution(uuid: uuid, isHandled: true)
        } catch {
            log.info(category: "CallHost", message: "VoIP push \(uuid) failed account resolution: \(error)")
            failPendingPush(uuid: uuid, reason: .failed)
        }
    }
    
    private func failPendingPush(uuid: UUID, reason: CXCallEndedReason) {
        guard let pending = pendingPushes.removeValue(forKey: uuid) else {
            return
        }
        pending.validationTask?.cancel()
        for buffered in pending.bufferedActions {
            switch buffered {
            case let .answer(action):
                action.fail()
            case let .setMuted(action):
                action.fail()
            }
        }
        if !pending.isCancelledByEnd {
            provider.reportCall(with: uuid, endedAt: nil, reason: reason)
        }
        pending.voipPushToken?.release()
        pending.activeCallToken?.release()
        finishPushResolution(uuid: uuid, isHandled: pending.isCancelledByEnd)
    }
    
    private func finishPushResolution(uuid: UUID, isHandled: Bool) {
        guard let resolution = pushResolutions.removeValue(forKey: uuid) else {
            return
        }
        for waiter in resolution.waiters {
            waiter.resume(returning: isHandled)
        }
    }
    
}

// MARK: - PKPushRegistryDelegate
extension CallHost: PKPushRegistryDelegate {
    
    nonisolated func pushRegistry(
        _ registry: PKPushRegistry,
        didUpdate pushCredentials: PKPushCredentials,
        for type: PKPushType,
    ) {
        guard type == .voIP else {
            return
        }
        let token = pushCredentials.token.hexEncodedString()
        MainActor.assumeIsolated {
            updateVoIPTokenState(.token(token))
        }
    }
    
    nonisolated func pushRegistry(
        _ registry: PKPushRegistry,
        didInvalidatePushTokenFor type: PKPushType,
    ) {
        guard type == .voIP else {
            return
        }
        let hasToken = registry.pushToken(for: .voIP) != nil
        guard !hasToken else {
            return
        }
        MainActor.assumeIsolated {
            updateVoIPTokenState(.remove)
        }
    }
    
    nonisolated func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void,
    ) {
        guard type == .voIP else {
            completion()
            return
        }
        MainActor.assumeIsolated {
            handleIncomingVoIPPush(dictionary: payload.dictionaryPayload, completion: completion)
        }
    }
    
    private func handleIncomingVoIPPush(
        dictionary: [AnyHashable: Any],
        completion: @escaping () -> Void,
    ) {
        guard isCallKitAvailable,
              let userID = dictionary["user_id"] as? String,
              !userID.isEmpty,
              let name = dictionary["name"] as? String,
              let messageID = dictionary["message_id"] as? String,
              !messageID.isEmpty
        else {
            sessionHost.logs.call.info(category: "CallHost", message: "Invalid VoIP push payload or CallKit unavailable")
            reportImmediateFailureCall(completion: completion)
            return
        }
        
        let parsedPayload: IncomingVoIPPayload
        if !name.isEmpty,
           let conversationID = dictionary["conversation_id"] as? String,
           !conversationID.isEmpty
        {
            if let service = activeService, let existingCall = service.groupCall(with: conversationID) {
                // PushKit notifications may deliver AFTER the invitation was delivered with WebSocket.
                // Report that call again to satisfy iOS PushKit requirements.
                service.reportDuplicateIncomingCall(existingCall, completion: completion)
                return
            }
            parsedPayload = .group(
                callUUID: UUID(),
                conversationID: conversationID,
                inviterID: userID,
                name: name,
            )
        } else if name.isEmpty,
                  let fullName = dictionary["full_name"] as? String,
                  let uuid = UUID(uuidString: messageID)
        {
            if let service = activeService, let existingCall = service.peerCall(with: uuid) {
                service.reportDuplicateIncomingCall(existingCall, completion: completion)
                return
            }
            parsedPayload = .peer(uuid: uuid, userID: userID, fullName: fullName)
        } else {
            sessionHost.logs.call.info(category: "CallHost", message: "Unrecognized VoIP push payload")
            reportImmediateFailureCall(completion: completion)
            return
        }
        
        let callUUID = parsedPayload.callUUID
        let voipPushToken = sessionHost.acquireKeepAlive(.voipPush(callUUID))
        let activeCallToken = sessionHost.acquireKeepAlive(.activeCall(callUUID))
        
        let pending = PendingPush(
            payload: parsedPayload,
            voipPushToken: voipPushToken,
            activeCallToken: activeCallToken,
            validationTask: nil,
            bufferedActions: [],
            isCancelledByEnd: false,
        )
        pendingPushes[callUUID] = pending
        if pushResolutions[callUUID] == nil {
            pushResolutions[callUUID] = PushResolution(payload: parsedPayload)
        }
        
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: parsedPayload.remoteHandleValue)
        update.localizedCallerName = parsedPayload.localizedCallerName
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        update.hasVideo = false
        
        sessionHost.logs.call.info(
            category: "CallHost",
            message: "Reporting incoming VoIP call \(callUUID.uuidString.lowercased())",
        )
        provider.reportNewIncomingCall(with: callUUID, update: update) { [weak self] error in
            Task { @MainActor in
                defer {
                    completion()
                }
                guard let self else {
                    return
                }
                if let error {
                    self.sessionHost.logs.call.error(
                        category: "CallHost",
                        message: "CallKit blocked VoIP push \(callUUID): \(error)",
                    )
                    if let pending = self.pendingPushes.removeValue(forKey: callUUID) {
                        pending.validationTask?.cancel()
                        for buffered in pending.bufferedActions {
                            switch buffered {
                            case let .answer(action):
                                action.fail()
                            case let .setMuted(action):
                                action.fail()
                            }
                        }
                        pending.voipPushToken?.release()
                        pending.activeCallToken?.release()
                    }
                    self.finishPushResolution(uuid: callUUID, isHandled: false)
                } else if var pending = self.pendingPushes[callUUID] {
                    pending.validationTask = Task { @MainActor [weak self] in
                        await self?.resolvePendingPush(uuid: callUUID)
                    }
                    self.pendingPushes[callUUID] = pending
                }
            }
        }
    }
    
}

// MARK: - CXProviderDelegate
extension CallHost: CXProviderDelegate {
    
    nonisolated func providerDidReset(_ provider: CXProvider) {
        
    }
    
    nonisolated func providerDidBegin(_ provider: CXProvider) {
        
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        MainActor.assumeIsolated {
            guard let adapter = activeService?.callKitAdapter else {
                action.fail()
                return
            }
            adapter.perform(startAction: action)
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        MainActor.assumeIsolated {
            if var pending = pendingPushes[action.callUUID] {
                pending.bufferedActions.append(.answer(action))
                pendingPushes[action.callUUID] = pending
                return
            }
            guard let adapter = activeService?.callKitAdapter else {
                action.fail()
                return
            }
            adapter.perform(answerAction: action)
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        MainActor.assumeIsolated {
            if var pending = pendingPushes[action.callUUID] {
                pending.isCancelledByEnd = true
                let remaining = pending.bufferedActions.filter { buffered in
                    switch buffered {
                    case let .answer(answerAction):
                        answerAction.fail()
                        return false
                    case .setMuted:
                        return true
                    }
                }
                pending.bufferedActions = remaining
                pendingPushes[action.callUUID] = pending
                action.fulfill()
                return
            }
            guard let adapter = activeService?.callKitAdapter else {
                action.fulfill()
                return
            }
            adapter.perform(endAction: action)
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        MainActor.assumeIsolated {
            if var pending = pendingPushes[action.callUUID] {
                pending.bufferedActions.append(.setMuted(action))
                pendingPushes[action.callUUID] = pending
                return
            }
            guard let adapter = activeService?.callKitAdapter else {
                action.fail()
                return
            }
            adapter.perform(setMutedAction: action)
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated {
            sessionHost.logs.call.info(category: "CallHost", message: "Provider reports audio session is activated")
            activeService?.audioSessionDidActivated(audioSession)
        }
        RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
            let session = RTCAudioSession.sharedInstance()
            session.audioSessionDidActivate(audioSession)
            session.isAudioEnabled = true
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated {
            sessionHost.logs.call.info(category: "CallHost", message: "Provider reports audio session is deactivated")
        }
        RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
            let session = RTCAudioSession.sharedInstance()
            session.audioSessionDidDeactivate(audioSession)
            session.isAudioEnabled = false
        }
    }
    
}
