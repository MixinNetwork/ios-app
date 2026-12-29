import UIKit
import AVFoundation
import CallKit
import PushKit
import MixinClient

@MainActor
final class CallHost: NSObject {
    
    // For test purposes
    static let isCallKitForbidden = false
    
    private enum Mode {
        case callKit
        case inApp
    }
    
    private enum AdoptionOutcome {
        case adopted
        case alreadyHandled
        case failed
        case cancelled
    }
    
    /// A call reported to CallKit by a VoIP push, but not stored in `CallService` yet.
    private struct PendingAdoption {
        let payload: VoIPPushPayload
        let voipKeepAlive: ProcessKeepAliveToken?
        let activeCallKeepAlive: ProcessKeepAliveToken?
        var resolutionTask: Task<Void, Never>?
        var pendingAnswer: CXAnswerCallAction?
        var pendingMute: CXSetMutedCallAction?
        var waiters: [UUID: CheckedContinuation<AdoptionOutcome, Never>] = [:]
    }
    
    private struct HostedCall {
        let uuid: UUID
        let key: CallKey
        var metadata: CallDisplayMetadata
        var isReportedToCallKit: Bool
        /// The user has ended it in CallKit, but it's not removed yet. Never let it ring again.
        var isEndedByUser = false
        /// Not nil until the call is stored in `CallService`. CallKit actions are held here meanwhile.
        var pendingAdoption: PendingAdoption?
    }
    
    let audioController: CallAudioController
    
    private(set) var voipTokenState: VoIPTokenState = .unknown
    
    private var isCallKitAvailable: Bool {
        !Self.isCallKitForbidden && AVAudioSession.sharedInstance().recordPermission == .granted
    }
    
    private unowned let sessionHost: AppSessionHost
    
    private let provider: CXProvider
    private let callController: CXCallController
    private let callObserver: CXCallObserver
    
    private weak var activeService: CallService?
    private var eventContinuation: AsyncStream<CallSystemEvent>.Continuation?
    private var pushRegistry: PKPushRegistry?
    
    private var mode: Mode = .inApp
    private var hostedCalls: [UUID: HostedCall] = [:]
    private var keyToUUID: [CallKey: UUID] = [:]
    
    init(sessionHost: AppSessionHost) {
        let config = CXProviderConfiguration()
        config.ringtoneSound = R.file.callCaf.filename
        config.iconTemplateImageData = R.image.call.ic_mixin()?.pngData()
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportsVideo = false
        config.supportedHandleTypes = [.generic]
        config.includesCallsInRecents = false
        
        self.sessionHost = sessionHost
        self.provider = CXProvider(configuration: config)
        self.callController = CXCallController(queue: .main)
        self.callObserver = CXCallObserver()
        self.audioController = CallAudioController { [unowned sessionHost] in
            sessionHost.logs.call
        }
        super.init()
        
        self.provider.setDelegate(self, queue: .main)
        self.audioController.onAudioOutputChanged = { [weak self] output in
            self?.eventContinuation?.yield(.audioOutputChanged(output))
        }
        refreshModeIfIdle()
    }
    
    func registerPushKitIfAvailable() {
        refreshModeIfIdle()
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
    
    private func refreshModeIfIdle() {
        guard hostedCalls.isEmpty else {
            return
        }
        let targetMode: Mode = isCallKitAvailable ? .callKit : .inApp
        if mode != targetMode {
            mode = targetMode
            audioController.setManualAudioEnabled(targetMode == .callKit)
            sessionHost.logs.call.info(category: "CallHost", message: "Switched call system mode to \(targetMode)")
        } else {
            audioController.setManualAudioEnabled(targetMode == .callKit)
        }
    }
    
    private func updateVoIPTokenState(_ state: VoIPTokenState) {
        voipTokenState = state
        eventContinuation?.yield(.voipTokenChanged(state))
    }
    
    private func makeCallUpdate(for metadata: CallDisplayMetadata) -> CXCallUpdate {
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: metadata.handleValue)
        update.localizedCallerName = metadata.localizedName
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        update.hasVideo = false
        return update
    }
    
    private func reportImmediateFailureCall(completion: @escaping () -> Void) {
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
    
    private func removeHostedCall(uuid: UUID) {
        guard let removed = hostedCalls.removeValue(forKey: uuid) else {
            return
        }
        if keyToUUID[removed.key] == uuid {
            keyToUUID.removeValue(forKey: removed.key)
        }
        if hostedCalls.isEmpty {
            refreshModeIfIdle()
        }
    }
    
    /// PushKit requires every push to be reported, even if the call is already known from WebSocket.
    private func reportDuplicateIncomingCall(_ hosted: HostedCall, completion: @escaping () -> Void) {
        let uuid = hosted.uuid
        let update = makeCallUpdate(for: hosted.metadata)
        provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
            let isAlreadyReported = (error as? CXErrorCodeIncomingCallError)?.code == .callUUIDAlreadyExists
            Task { @MainActor in
                defer {
                    completion()
                }
                guard let self, error == nil || isAlreadyReported else {
                    return
                }
                if let hosted = self.hostedCalls[uuid], !hosted.isEndedByUser {
                    self.hostedCalls[uuid]?.isReportedToCallKit = true
                } else {
                    // Ended before or while being reported
                    self.provider.reportCall(with: uuid, endedAt: nil, reason: .remoteEnded)
                }
            }
        }
    }
    
    private func resolvePendingPush(uuid: UUID) async {
        let log = sessionHost.logs.call
        guard let lockManager = sessionHost.lockManager else {
            log.info(category: "CallHost", message: "No lock manager for VoIP push \(uuid); failing call")
            failPendingAdoption(uuid: uuid, reason: .failed, outcome: .failed)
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
                failPendingAdoption(uuid: uuid, reason: .failed, outcome: .failed)
                return
            }
            guard let adopting = hostedCalls[uuid]?.pendingAdoption else {
                return
            }
            let result = await session.calls.adoptIncomingVoIPCall(
                payload: adopting.payload,
                activeCallKeepAlive: adopting.activeCallKeepAlive,
            )
            switch result {
            case .adopted:
                finishPendingAdoption(uuid: uuid)
            case .alreadyHandled:
                failPendingAdoption(uuid: uuid, reason: .unanswered, outcome: .alreadyHandled)
            case .failed:
                failPendingAdoption(uuid: uuid, reason: .failed, outcome: .failed)
            }
        } catch {
            log.info(category: "CallHost", message: "VoIP push \(uuid) failed account resolution: \(error)")
            failPendingAdoption(uuid: uuid, reason: .failed, outcome: .failed)
        }
    }
    
    /// Hands the call over to `CallService`, then replays the actions received during the adoption.
    private func finishPendingAdoption(uuid: UUID) {
        guard let hosted = hostedCalls[uuid], let pending = hosted.pendingAdoption else {
            // Given up during the adoption, e.g. CXProvider did reset
            eventContinuation?.yield(.systemReset)
            return
        }
        hostedCalls[uuid]?.pendingAdoption = nil
        if hosted.isEndedByUser {
            let responder = ActionResponder { _ in }
            eventContinuation?.yield(.performEnd(id: uuid, responder: responder))
        } else {
            if let action = pending.pendingMute {
                let responder = makeSimpleResponder(action: action)
                eventContinuation?.yield(.performSetMuted(id: uuid, isMuted: action.isMuted, responder: responder))
            }
            if let action = pending.pendingAnswer {
                let responder = makeAnswerResponder(action: action)
                eventContinuation?.yield(.performAnswer(id: uuid, responder: responder))
            }
        }
        pending.voipKeepAlive?.release()
        for waiter in pending.waiters.values {
            waiter.resume(returning: .adopted)
        }
    }
    
    private func failPendingAdoption(
        uuid: UUID,
        reason: CXCallEndedReason,
        outcome: AdoptionOutcome,
    ) {
        guard let hosted = hostedCalls[uuid], let pending = hosted.pendingAdoption else {
            return
        }
        removeHostedCall(uuid: uuid)
        pending.resolutionTask?.cancel()
        pending.pendingAnswer?.fail()
        pending.pendingMute?.fail()
        if hosted.isReportedToCallKit {
            provider.reportCall(with: uuid, endedAt: nil, reason: reason)
        }
        pending.voipKeepAlive?.release()
        pending.activeCallKeepAlive?.release()
        for waiter in pending.waiters.values {
            // The call won't be adopted once it's declined, don't let WebSocket ring it again
            waiter.resume(returning: hosted.isEndedByUser ? .alreadyHandled : outcome)
        }
    }
    
    private func makeSimpleResponder(action: CXCallAction) -> ActionResponder {
        ActionResponder { succeeded in
            Task { @MainActor in
                if succeeded {
                    action.fulfill()
                } else {
                    action.fail()
                }
            }
        }
    }
    
    private func makeAnswerResponder(action: CXAnswerCallAction) -> ActionResponder {
        ActionResponder { [weak self] succeeded in
            Task { @MainActor in
                guard succeeded else {
                    action.fail()
                    return
                }
                if let audioController = self?.audioController {
                    await audioController.configureForCallKitAnswer()
                }
                action.fulfill()
            }
        }
    }
    
    private func makeEndResponder(action: CXEndCallAction, shouldDisableAudioOnSuccess: Bool) -> ActionResponder {
        ActionResponder { [weak self] succeeded in
            Task { @MainActor in
                guard succeeded else {
                    action.fail()
                    return
                }
                if shouldDisableAudioOnSuccess, let audioController = self?.audioController {
                    await audioController.disableRTCAudioForCallSwap()
                }
                action.fulfill()
            }
        }
    }
    
}

// MARK: - CallSystemInterface
extension CallHost: CallSystemInterface {
    
    func attach(service: CallService) -> (
        events: AsyncStream<CallSystemEvent>,
        voipTokenState: VoIPTokenState,
        audioOutput: CallAudioOutput,
    ) {
        activeService = service
        eventContinuation?.finish()
        let (stream, continuation) = AsyncStream.makeStream(of: CallSystemEvent.self)
        eventContinuation = continuation
        return (stream, voipTokenState, audioController.audioOutput)
    }
    
    func detach(service: CallService) async {
        guard activeService === service else {
            return
        }
        activeService = nil
        eventContinuation?.finish()
        eventContinuation = nil
        let pendingUUIDs = hostedCalls.values
            .filter { $0.pendingAdoption != nil }
            .map(\.uuid)
        for uuid in pendingUUIDs {
            failPendingAdoption(uuid: uuid, reason: .failed, outcome: .failed)
        }
    }
    
    nonisolated func acquireCallKeepAlive(id: UUID) -> ProcessKeepAliveToken? {
        sessionHost.acquireKeepAlive(.activeCall(id))
    }
    
    func waitForPendingAdoption(key: CallKey) async -> Bool {
        var isHandled = false
        while let uuid = keyToUUID[key], hostedCalls[uuid]?.pendingAdoption != nil {
            guard !Task.isCancelled else {
                return false
            }
            let waiterID = UUID()
            let outcome = await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    hostedCalls[uuid]?.pendingAdoption?.waiters[waiterID] = continuation
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    let waiter = self?.hostedCalls[uuid]?.pendingAdoption?.waiters.removeValue(forKey: waiterID)
                    waiter?.resume(returning: .cancelled)
                }
            }
            switch outcome {
            case .adopted, .alreadyHandled:
                isHandled = true
            case .failed:
                isHandled = false
            case .cancelled:
                return false
            }
        }
        return isHandled
    }
    
    func claimIncomingCall(
        key: CallKey,
        metadata: CallDisplayMetadata,
    ) async -> IncomingClaimResult {
        var isHandledByPush = false
        while let uuid = keyToUUID[key], let hosted = hostedCalls[uuid] {
            guard hosted.pendingAdoption != nil else {
                return .alreadyAdopted(uuid)
            }
            isHandledByPush = await waitForPendingAdoption(key: key)
            guard !Task.isCancelled else {
                return .alreadyHandled
            }
        }
        guard !isHandledByPush else {
            return .alreadyHandled
        }
        
        refreshModeIfIdle()
        let uuid: UUID = switch key {
        case let .peer(peerUUID):
            peerUUID
        case .group:
            UUID()
        }
        hostedCalls[uuid] = HostedCall(
            uuid: uuid,
            key: key,
            metadata: metadata,
            isReportedToCallKit: false,
            pendingAdoption: nil,
        )
        keyToUUID[key] = uuid
        return .reserved(uuid)
    }
    
    func reportIncomingCall(
        id: UUID,
        metadata: CallDisplayMetadata,
    ) async throws(CallError) -> Bool {
        guard var hosted = hostedCalls[id] else {
            throw .missingCall(uuid: id)
        }
        hosted.metadata = metadata
        hostedCalls[id] = hosted
        audioController.activateAudioSession()
        
        switch mode {
        case .callKit:
            let update = makeCallUpdate(for: metadata)
            let reportError: (any Error)? = await withCheckedContinuation { continuation in
                provider.reportNewIncomingCall(with: id, update: update) { error in
                    let isAlreadyReported = (error as? CXErrorCodeIncomingCallError)?.code == .callUUIDAlreadyExists
                    continuation.resume(returning: isAlreadyReported ? nil : error)
                }
            }
            if let reportError {
                if let cxError = reportError as? CXErrorCodeIncomingCallError,
                   [.filteredByBlockList, .filteredByDoNotDisturb].contains(cxError.code)
                {
                    throw .callKitBlocked(reportError)
                }
                throw .invalidState(description: "CallKit rejected incoming call: \(reportError)")
            }
            guard hostedCalls[id] != nil else {
                // Ended while being reported, CallKit is ringing a call which doesn't exist
                provider.reportCall(with: id, endedAt: nil, reason: .remoteEnded)
                throw .missingCall(uuid: id)
            }
            hostedCalls[id]?.isReportedToCallKit = true
            return false
            
        case .inApp:
            let isGranted = await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
            guard hostedCalls[id] != nil else {
                throw .missingCall(uuid: id)
            }
            guard isGranted else {
                if UIApplication.shared.applicationState != .active {
                    if metadata.isGroup {
                        NotificationManager.shared.requestDeclinedGroupCallNotification(
                            localizedName: metadata.localizedName,
                            messageId: id.uuidString.lowercased(),
                        )
                    } else {
                        NotificationManager.shared.requestDeclinedCallNotification(
                            username: metadata.localizedName,
                            messageId: id.uuidString.lowercased(),
                        )
                    }
                }
                throw .microphonePermissionDenied
            }
            let hasOtherCall = hostedCalls.keys.contains { $0 != id } || !callObserver.calls.isEmpty
            guard !hasOtherCall else {
                throw .busy
            }
            audioController.playIncomingRingtone()
            if let sceneDelegate = UIApplication.shared.firstWindowScene?.delegate as? SceneDelegate {
                sceneDelegate.galleryWindow?.galleryViewController.dismiss(
                    transitionViewInitialOffsetY: 0,
                    completion: nil,
                )
            }
            audioController.retainDisplayAwakening()
            return true
        }
    }
    
    func requestStartCall(
        id: UUID,
        key: CallKey,
        metadata: CallDisplayMetadata,
    ) async throws(CallError) {
        guard hostedCalls.isEmpty else {
            throw .busy
        }
        let isGranted = await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        guard isGranted else {
            throw .microphonePermissionDenied
        }
        guard hostedCalls.isEmpty else {
            throw .busy
        }
        
        refreshModeIfIdle()
        registerPushKitIfAvailable()
        
        audioController.activateAudioSession()
        let entry = HostedCall(
            uuid: id,
            key: key,
            metadata: metadata,
            isReportedToCallKit: mode == .callKit,
            pendingAdoption: nil,
        )
        hostedCalls[id] = entry
        keyToUUID[key] = id
        
        switch mode {
        case .callKit:
            let action = CXStartCallAction(
                call: id,
                handle: CXHandle(type: .generic, value: metadata.handleValue),
            )
            let transactionError: (any Error)? = await withCheckedContinuation { continuation in
                callController.requestTransaction(with: action) { error in
                    continuation.resume(returning: error)
                }
            }
            if let transactionError {
                removeHostedCall(uuid: id)
                if hostedCalls.isEmpty {
                    audioController.deactivateAudioSession()
                }
                throw .invalidState(description: "CallKit start transaction failed: \(transactionError)")
            }
            
        case .inApp:
            guard callObserver.calls.isEmpty else {
                removeHostedCall(uuid: id)
                audioController.deactivateAudioSession()
                throw .busy
            }
            let started: Bool = await withCheckedContinuation { continuation in
                let responder = ActionResponder { succeeded in
                    continuation.resume(returning: succeeded)
                }
                eventContinuation?.yield(.performStart(id: id, responder: responder))
            }
            guard started else {
                removeHostedCall(uuid: id)
                if hostedCalls.isEmpty {
                    audioController.deactivateAudioSession()
                }
                throw .invalidState(description: "In-app start call failed")
            }
            guard hostedCalls[id] != nil else {
                throw .missingCall(uuid: id)
            }
            await audioController.activateInAppAudioSession()
            eventContinuation?.yield(.audioSessionActivated)
        }
    }
    
    func requestAnswerCall(id: UUID) async throws(CallError) {
        guard let hosted = hostedCalls[id] else {
            throw .missingCall(uuid: id)
        }
        if hosted.isReportedToCallKit {
            let action = CXAnswerCallAction(call: id)
            let error: (any Error)? = await withCheckedContinuation { continuation in
                callController.requestTransaction(with: action) { error in
                    continuation.resume(returning: error)
                }
            }
            if let error {
                throw .invalidState(description: "CallKit answer transaction failed: \(error)")
            }
        } else {
            audioController.stopRingtone()
            audioController.releaseDisplayAwakening()
            let answered: Bool = await withCheckedContinuation { continuation in
                let responder = ActionResponder { succeeded in
                    continuation.resume(returning: succeeded)
                }
                eventContinuation?.yield(.performAnswer(id: id, responder: responder))
            }
            if !answered {
                throw .invalidState(description: "In-app answer failed")
            }
        }
    }
    
    func requestEndCall(id: UUID) async throws(CallError) {
        guard let hosted = hostedCalls[id] else {
            throw .missingCall(uuid: id)
        }
        if hosted.isReportedToCallKit {
            let action = CXEndCallAction(call: id)
            let error: (any Error)? = await withCheckedContinuation { continuation in
                callController.requestTransaction(with: action) { error in
                    continuation.resume(returning: error)
                }
            }
            if let error {
                throw .invalidState(description: "CallKit end transaction failed: \(error)")
            }
        } else {
            audioController.stopRingtone()
            audioController.releaseDisplayAwakening()
            let _: Bool = await withCheckedContinuation { continuation in
                let responder = ActionResponder { succeeded in
                    continuation.resume(returning: succeeded)
                }
                eventContinuation?.yield(.performEnd(id: id, responder: responder))
            }
        }
    }
    
    func requestSetMuted(id: UUID, isMuted: Bool) async throws(CallError) {
        guard let hosted = hostedCalls[id] else {
            throw .missingCall(uuid: id)
        }
        if hosted.isReportedToCallKit {
            let action = CXSetMutedCallAction(call: id, muted: isMuted)
            let error: (any Error)? = await withCheckedContinuation { continuation in
                callController.requestTransaction(with: action) { error in
                    continuation.resume(returning: error)
                }
            }
            if let error {
                throw .invalidState(description: "CallKit mute transaction failed: \(error)")
            }
        } else {
            let succeeded: Bool = await withCheckedContinuation { continuation in
                let responder = ActionResponder { ok in
                    continuation.resume(returning: ok)
                }
                eventContinuation?.yield(.performSetMuted(id: id, isMuted: isMuted, responder: responder))
            }
            if !succeeded {
                throw .missingCall(uuid: id)
            }
        }
    }
    
    func updateCall(id: UUID, localizedName: String) async {
        guard var hosted = hostedCalls[id] else {
            return
        }
        hosted.metadata = CallDisplayMetadata(
            handleValue: hosted.metadata.handleValue,
            localizedName: localizedName,
            isGroup: hosted.metadata.isGroup,
        )
        hostedCalls[id] = hosted
        if hosted.isReportedToCallKit {
            let update = CXCallUpdate()
            update.localizedCallerName = localizedName
            provider.reportCall(with: id, updated: update)
        }
    }
    
    func reportOutgoingConnecting(id: UUID) async {
        if mode == .callKit {
            provider.reportOutgoingCall(with: id, startedConnectingAt: nil)
        }
    }
    
    func reportOutgoingConnected(id: UUID) async {
        if mode == .callKit {
            provider.reportOutgoingCall(with: id, connectedAt: nil)
        }
    }
    
    func reportCallEnded(
        id: UUID,
        reason: Call.EndedReason,
        side: Call.EndedSide,
    ) async {
        guard let hosted = hostedCalls[id] else {
            return
        }
        let cxReason: CXCallEndedReason? = switch reason {
        case .busy, .declined, .ended:
            side == .remote ? .remoteEnded : nil
        case .cancelled:
            .unanswered
        case .failed:
            .failed
        }
        if hosted.pendingAdoption != nil {
            failPendingAdoption(uuid: id, reason: cxReason ?? .failed, outcome: .alreadyHandled)
        } else {
            removeHostedCall(uuid: id)
            if hosted.isReportedToCallKit, let cxReason {
                provider.reportCall(with: id, endedAt: nil, reason: cxReason)
            }
        }
        if hostedCalls.isEmpty {
            audioController.deactivateAudioSession()
        }
    }
    
    func activateAudioSession() async {
        audioController.activateAudioSession()
    }
    
    func playOutgoingRingtone() async {
        audioController.playOutgoingRingtone()
    }
    
    func stopRingtone() async {
        audioController.stopRingtone()
    }
    
    func vibrateOnce() async {
        audioController.vibrateOnce()
    }
    
    func setAudioOutput(_ output: CallAudioOutput) async {
        audioController.setAudioOutput(output)
    }
    
    func deactivateAudioIfIdle() async {
        if hostedCalls.isEmpty {
            audioController.deactivateAudioSession()
        }
    }
    
    func isWebRTCLogEnabled() async -> Bool {
        audioController.isWebRTCLogEnabled
    }
    
    func setWebRTCLogEnabled(_ enabled: Bool, directory: URL) async {
        audioController.setWebRTCLogEnabled(enabled, directory: directory)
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
        guard registry.pushToken(for: .voIP) == nil else {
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
        
        let parsedPayload: VoIPPushPayload
        if !name.isEmpty,
           let conversationID = dictionary["conversation_id"] as? String,
           !conversationID.isEmpty
        {
            let key = CallKey.group(conversationID: conversationID)
            if let existingUUID = keyToUUID[key], let existing = hostedCalls[existingUUID] {
                reportDuplicateIncomingCall(existing, completion: completion)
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
            let key = CallKey.peer(uuid)
            if let existingUUID = keyToUUID[key], let existing = hostedCalls[existingUUID] {
                reportDuplicateIncomingCall(existing, completion: completion)
                return
            }
            parsedPayload = .peer(uuid: uuid, userID: userID, fullName: fullName)
        } else {
            sessionHost.logs.call.info(category: "CallHost", message: "Unrecognized VoIP push payload")
            reportImmediateFailureCall(completion: completion)
            return
        }
        
        refreshModeIfIdle()
        let callUUID = parsedPayload.callUUID
        let key = parsedPayload.key
        let metadata = CallDisplayMetadata(
            handleValue: parsedPayload.remoteHandleValue,
            localizedName: parsedPayload.localizedCallerName,
            isGroup: {
                switch parsedPayload {
                case .peer:
                    false
                case .group:
                    true
                }
            }(),
        )
        let voipKeepAlive = sessionHost.acquireKeepAlive(.voipPush(callUUID))
        let activeCallKeepAlive = sessionHost.acquireKeepAlive(.activeCall(callUUID))
        let adoption = PendingAdoption(
            payload: parsedPayload,
            voipKeepAlive: voipKeepAlive,
            activeCallKeepAlive: activeCallKeepAlive,
        )
        hostedCalls[callUUID] = HostedCall(
            uuid: callUUID,
            key: key,
            metadata: metadata,
            isReportedToCallKit: true,
            pendingAdoption: adoption,
        )
        keyToUUID[key] = callUUID
        
        let update = makeCallUpdate(for: metadata)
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
                    self.hostedCalls[callUUID]?.isReportedToCallKit = false
                    self.failPendingAdoption(uuid: callUUID, reason: .failed, outcome: .failed)
                } else if self.hostedCalls[callUUID]?.pendingAdoption != nil {
                    let task = Task { @MainActor [weak self] in
                        guard let self else {
                            return
                        }
                        await self.resolvePendingPush(uuid: callUUID)
                    }
                    self.hostedCalls[callUUID]?.pendingAdoption?.resolutionTask = task
                }
            }
        }
    }
    
}

// MARK: - CXProviderDelegate
extension CallHost: CXProviderDelegate {
    
    nonisolated func providerDidReset(_ provider: CXProvider) {
        MainActor.assumeIsolated {
            sessionHost.logs.call.warning(category: "CallHost", message: "CXProvider did reset")
            for uuid in Array(hostedCalls.keys) {
                // CXProvider has already dropped all calls
                hostedCalls[uuid]?.isReportedToCallKit = false
                if hostedCalls[uuid]?.pendingAdoption != nil {
                    failPendingAdoption(uuid: uuid, reason: .failed, outcome: .alreadyHandled)
                } else {
                    removeHostedCall(uuid: uuid)
                }
            }
            audioController.deactivateAudioSession()
            eventContinuation?.yield(.systemReset)
            refreshModeIfIdle()
        }
    }
    
    nonisolated func providerDidBegin(_ provider: CXProvider) {
        
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        MainActor.assumeIsolated {
            guard eventContinuation != nil else {
                action.fail()
                return
            }
            let responder = makeSimpleResponder(action: action)
            eventContinuation?.yield(.performStart(id: action.callUUID, responder: responder))
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        MainActor.assumeIsolated {
            if let hosted = hostedCalls[action.callUUID], let pending = hosted.pendingAdoption {
                if hosted.isEndedByUser {
                    action.fail()
                } else {
                    pending.pendingAnswer?.fail()
                    hostedCalls[action.callUUID]?.pendingAdoption?.pendingAnswer = action
                }
                return
            }
            guard eventContinuation != nil else {
                action.fail()
                return
            }
            let responder = makeAnswerResponder(action: action)
            eventContinuation?.yield(.performAnswer(id: action.callUUID, responder: responder))
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        MainActor.assumeIsolated {
            hostedCalls[action.callUUID]?.isEndedByUser = true
            if let pending = hostedCalls[action.callUUID]?.pendingAdoption {
                pending.pendingAnswer?.fail()
                pending.pendingMute?.fulfill()
                hostedCalls[action.callUUID]?.pendingAdoption?.pendingAnswer = nil
                hostedCalls[action.callUUID]?.pendingAdoption?.pendingMute = nil
                hostedCalls[action.callUUID]?.isReportedToCallKit = false
                action.fulfill()
                return
            }
            guard let service = activeService, eventContinuation != nil else {
                action.fulfill()
                return
            }
            let isEndingActiveCall = service.activeCallUUID == action.callUUID
            let responder = makeEndResponder(
                action: action,
                shouldDisableAudioOnSuccess: isEndingActiveCall,
            )
            eventContinuation?.yield(.performEnd(id: action.callUUID, responder: responder))
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        MainActor.assumeIsolated {
            if let hosted = hostedCalls[action.callUUID], let pending = hosted.pendingAdoption {
                if hosted.isEndedByUser {
                    action.fulfill()
                } else {
                    pending.pendingMute?.fulfill()
                    hostedCalls[action.callUUID]?.pendingAdoption?.pendingMute = action
                }
                return
            }
            guard eventContinuation != nil else {
                action.fail()
                return
            }
            let responder = makeSimpleResponder(action: action)
            eventContinuation?.yield(
                .performSetMuted(id: action.callUUID, isMuted: action.isMuted, responder: responder),
            )
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated {
            sessionHost.logs.call.info(category: "CallHost", message: "Provider reports audio session is activated")
            audioController.handleProviderActivatedAudioSession(audioSession)
            eventContinuation?.yield(.audioSessionActivated)
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated {
            sessionHost.logs.call.info(category: "CallHost", message: "Provider reports audio session is deactivated")
            audioController.handleProviderDeactivatedAudioSession(audioSession)
        }
    }
    
}
