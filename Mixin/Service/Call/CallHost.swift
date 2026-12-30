import UIKit
import AVFoundation
import CallKit
import PushKit
import MixinClient

enum CallKey: Hashable, Sendable {
    case peer(UUID)
    case group(conversationID: String)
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

enum IncomingCallPresentation: Equatable, Sendable {
    case systemCallKit
    case inAppUI
}

enum VoIPAdoptionResult: Equatable, Sendable {
    case adopted
    case alreadyHandled
    case failed
}

@MainActor
final class CallHost: NSObject {
    
    // For test purposes
    static let isCallKitForbidden = false
    
    private enum Mode {
        case callKit
        case inApp
    }
    
    /// A call reported to CallKit by a VoIP push, but not stored in `CallService` yet.
    @MainActor
    private final class PendingAdoption {
        
        let payload: VoIPPushPayload
        
        var voipKeepAlive: ProcessKeepAliveToken?
        var activeCallKeepAlive: ProcessKeepAliveToken?
        var resolutionTask: Task<Void, Never>?
        var pendingAnswer: CXAnswerCallAction?
        var pendingMute: CXSetMutedCallAction?
        
        private var waiters: [CheckedContinuation<VoIPAdoptionResult, Never>] = []
        private var result: VoIPAdoptionResult?
        
        init(
            payload: VoIPPushPayload,
            voipKeepAlive: ProcessKeepAliveToken?,
            activeCallKeepAlive: ProcessKeepAliveToken?,
        ) {
            self.payload = payload
            self.voipKeepAlive = voipKeepAlive
            self.activeCallKeepAlive = activeCallKeepAlive
        }
        
        /// Not cancellable, but `CallHost` finishes every pending adoption when `CallService` detaches.
        func wait() async -> VoIPAdoptionResult {
            if let result {
                return result
            }
            return await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
        
        func finish(with result: VoIPAdoptionResult) {
            guard self.result == nil else {
                return
            }
            self.result = result
            for waiter in waiters {
                waiter.resume(returning: result)
            }
            waiters.removeAll()
        }
        
        func releaseKeepAlives() {
            voipKeepAlive?.release()
            voipKeepAlive = nil
            activeCallKeepAlive?.release()
            activeCallKeepAlive = nil
        }
        
    }
    
    private enum Phase {
        
        /// Reported to CallKit by a VoIP push, waiting for `CallService` to adopt it.
        case adopting(PendingAdoption)
        /// Ended by the user in CallKit before `CallService` finished adopting the VoIP push.
        case adoptingEndedByUser(PendingAdoption)
        /// Blocked by CallKit (e.g., DND / block list); resolving session to send decline signal and save history.
        case adoptingBlocked(PendingAdoption, CallError)
        /// Owned by `CallService`.
        case active
        /// Ended by the user in CallKit, waiting for `CallService` to finish it.
        case activeEndedByUser
        
        var pendingAdoption: PendingAdoption? {
            switch self {
            case let .adopting(pending), let .adoptingEndedByUser(pending), let .adoptingBlocked(pending, _):
                pending
            case .active, .activeEndedByUser:
                nil
            }
        }
        
    }
    
    private struct HostedCall {
        let uuid: UUID
        let key: CallKey
        var metadata: CallDisplayMetadata
        var phase: Phase
        var isReportedToCallKit: Bool
    }
    
    let audioController: CallAudioController
    let webRTCLogger = WebRTCFileLogger()
    
    private(set) var voipTokenState: VoIPTokenState = .unknown
    
    private var isCallKitAvailable: Bool {
        !Self.isCallKitForbidden && AVAudioSession.sharedInstance().recordPermission == .granted
    }
    
    private unowned let sessionHost: AppSessionHost
    
    private let provider: CXProvider
    private let callController: CXCallController
    private let callObserver: CXCallObserver
    
    private weak var activeService: CallService?
    private var pushRegistry: PKPushRegistry?
    
    private var mode: Mode = .inApp
    private var hostedCalls: [UUID: HostedCall] = [:]
    private var endingCallTasks: [UUID: Task<Void, Never>] = [:]
    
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
        self.audioController.onAudioOutputChanged = { [weak self] in
            self?.activeService?.handleAudioOutputChanged()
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
    
    func attach(service: CallService) -> VoIPTokenState {
        activeService = service
        return voipTokenState
    }
    
    func detach(service: CallService) {
        guard activeService === service else {
            return
        }
        activeService = nil
        let pendingUUIDs = hostedCalls.values
            .filter { $0.phase.pendingAdoption != nil }
            .map(\.uuid)
        for uuid in pendingUUIDs {
            failPendingAdoption(uuid: uuid, reason: .failed, result: .failed)
        }
    }
    
    nonisolated func acquireCallKeepAlive(id: UUID) -> ProcessKeepAliveToken? {
        sessionHost.acquireKeepAlive(.activeCall(id))
    }
    
    func acquireCallTeardownKeepAlive(id: UUID) -> ProcessKeepAliveToken? {
        sessionHost.acquireKeepAliveWithBackgroundTask(.activeCall(id))
    }
    
    /// Suspends while a VoIP push of `key` is being adopted. Returns `nil` if there is no such push.
    func waitForPendingAdoption(key: CallKey) async -> VoIPAdoptionResult? {
        var result: VoIPAdoptionResult?
        while let pending = hostedCall(for: key)?.phase.pendingAdoption {
            result = await pending.wait()
        }
        return result
    }
    
    /// Waits for the push of `key` like `waitForPendingAdoption(key:)`, then reserves a UUID for the
    /// incoming call if no push has taken care of it. A reserved call must be given back with
    /// `reportCallEnded(id:reason:side:)`.
    func claimIncomingCall(
        key: CallKey,
        metadata: CallDisplayMetadata,
    ) async -> IncomingClaimResult {
        while let hosted = hostedCall(for: key) {
            switch hosted.phase {
            case .active:
                return .alreadyAdopted(hosted.uuid)
            case .activeEndedByUser:
                return .alreadyHandled
            case .adopting, .adoptingEndedByUser, .adoptingBlocked:
                switch await waitForPendingAdoption(key: key) {
                case .adopted:
                    continue
                case .alreadyHandled:
                    return .alreadyHandled
                case .failed, .none:
                    guard !Task.isCancelled else {
                        return .alreadyHandled
                    }
                }
            }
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
            phase: .active,
            isReportedToCallKit: false,
        )
        return .reserved(uuid)
    }
    
    /// Reports a reserved incoming call to CallKit (or activates in-app ringing when CallKit is unavailable).
    func reportIncomingCall(
        id: UUID,
        metadata: CallDisplayMetadata,
    ) async throws(CallError) -> IncomingCallPresentation {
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
            guard let phase = hostedCalls[id]?.phase else {
                // Ended while being reported, CallKit is ringing a call which doesn't exist
                provider.reportCall(with: id, endedAt: nil, reason: .remoteEnded)
                throw .missingCall(uuid: id)
            }
            switch phase {
            case .adopting, .active, .activeEndedByUser:
                hostedCalls[id]?.isReportedToCallKit = true
            case .adoptingEndedByUser, .adoptingBlocked:
                break
            }
            return .systemCallKit
            
        case .inApp:
            let isGranted = await requestRecordPermission()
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
            return .inAppUI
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
        let isGranted = await requestRecordPermission()
        guard isGranted else {
            throw .microphonePermissionDenied
        }
        guard hostedCalls.isEmpty else {
            throw .busy
        }
        
        refreshModeIfIdle()
        registerPushKitIfAvailable()
        
        audioController.activateAudioSession()
        hostedCalls[id] = HostedCall(
            uuid: id,
            key: key,
            metadata: metadata,
            phase: .active,
            isReportedToCallKit: mode == .callKit,
        )
        
        switch mode {
        case .callKit:
            let action = CXStartCallAction(
                call: id,
                handle: CXHandle(type: .generic, value: metadata.handleValue),
            )
            do {
                try await requestTransaction(action)
            } catch {
                removeHostedCall(uuid: id)
                if hostedCalls.isEmpty {
                    audioController.deactivateAudioSession()
                }
                throw error
            }
            
        case .inApp:
            guard callObserver.calls.isEmpty else {
                removeHostedCall(uuid: id)
                audioController.deactivateAudioSession()
                throw .busy
            }
            let started = await activeService?.performStartCall(id: id) ?? false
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
            activeService?.handleAudioSessionActivated()
        }
    }
    
    func requestAnswerCall(id: UUID) async throws(CallError) {
        guard let hosted = hostedCalls[id] else {
            throw .missingCall(uuid: id)
        }
        if hosted.isReportedToCallKit {
            try await requestTransaction(CXAnswerCallAction(call: id))
        } else {
            audioController.stopRingtone()
            audioController.releaseDisplayAwakening()
            let answered = await activeService?.performAnswerCall(id: id) ?? false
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
            try await requestTransaction(CXEndCallAction(call: id))
        } else {
            audioController.stopRingtone()
            audioController.releaseDisplayAwakening()
            _ = await activeService?.performEndCall(id: id)
        }
    }
    
    func requestSetMuted(id: UUID, isMuted: Bool) async throws(CallError) {
        guard let hosted = hostedCalls[id] else {
            throw .missingCall(uuid: id)
        }
        if hosted.isReportedToCallKit {
            try await requestTransaction(CXSetMutedCallAction(call: id, muted: isMuted))
        } else {
            let succeeded = activeService?.performSetMuted(id: id, isMuted: isMuted) ?? false
            if !succeeded {
                throw .missingCall(uuid: id)
            }
        }
    }
    
    func updateCall(id: UUID, localizedName: String) {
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
    
    func reportOutgoingConnecting(id: UUID) {
        if mode == .callKit {
            provider.reportOutgoingCall(with: id, startedConnectingAt: nil)
        }
    }
    
    func reportOutgoingConnected(id: UUID) {
        if mode == .callKit {
            provider.reportOutgoingCall(with: id, connectedAt: nil)
        }
    }
    
    func reportCallEnded(
        id: UUID,
        reason: Call.EndedReason,
        side: Call.EndedSide,
    ) {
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
        switch hosted.phase {
        case .adopting, .adoptingEndedByUser, .adoptingBlocked:
            failPendingAdoption(uuid: id, reason: cxReason ?? .failed, result: .alreadyHandled)
        case .active, .activeEndedByUser:
            removeHostedCall(uuid: id)
            if hosted.isReportedToCallKit, let cxReason {
                provider.reportCall(with: id, endedAt: nil, reason: cxReason)
            }
        }
        if hostedCalls.isEmpty {
            audioController.deactivateAudioSession()
        }
    }
    
    func deactivateAudioIfIdle() {
        if hostedCalls.isEmpty {
            audioController.deactivateAudioSession()
        }
    }
    
    private func refreshModeIfIdle() {
        guard hostedCalls.isEmpty else {
            return
        }
        let targetMode: Mode = isCallKitAvailable ? .callKit : .inApp
        if mode != targetMode {
            mode = targetMode
            sessionHost.logs.call.info(category: "CallHost", message: "Switched call system mode to \(targetMode)")
        }
        audioController.setManualAudioEnabled(targetMode == .callKit)
    }
    
    private func updateVoIPTokenState(_ state: VoIPTokenState) {
        guard voipTokenState != state else {
            return
        }
        voipTokenState = state
        activeService?.handleVoIPTokenChanged(state)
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
    
    private func requestTransaction(_ action: CXCallAction) async throws(CallError) {
        let error: (any Error)? = await withCheckedContinuation { continuation in
            callController.requestTransaction(with: action) { error in
                continuation.resume(returning: error)
            }
        }
        if let error {
            throw .invalidState(description: "CallKit transaction failed for \(type(of: action)): \(error)")
        }
    }
    
    private func requestRecordPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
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
    
    private func hostedCall(for key: CallKey) -> HostedCall? {
        hostedCalls.values.first { $0.key == key }
    }
    
    private func removeHostedCall(uuid: UUID) {
        if hostedCalls.removeValue(forKey: uuid) != nil {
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
                switch self.hostedCalls[uuid]?.phase {
                case .adopting, .active:
                    self.hostedCalls[uuid]?.isReportedToCallKit = true
                case .adoptingEndedByUser, .adoptingBlocked, .activeEndedByUser, .none:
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
            failPendingAdoption(uuid: uuid, reason: .failed, result: .failed)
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
                failPendingAdoption(uuid: uuid, reason: .failed, result: .failed)
                return
            }
            guard let phase = hostedCalls[uuid]?.phase else {
                return
            }
            switch phase {
            case let .adoptingBlocked(pending, blockError):
                await session.calls.handleBlockedVoIPCall(
                    payload: pending.payload,
                    error: blockError,
                )
                failPendingAdoption(uuid: uuid, reason: .failed, result: .alreadyHandled)
            case let .adopting(adopting), let .adoptingEndedByUser(adopting):
                let result = await session.calls.adoptIncomingVoIPCall(
                    payload: adopting.payload,
                    activeCallKeepAlive: adopting.activeCallKeepAlive,
                )
                switch result {
                case .adopted:
                    adopting.activeCallKeepAlive = nil
                    finishPendingAdoption(uuid: uuid)
                case .alreadyHandled:
                    failPendingAdoption(uuid: uuid, reason: .unanswered, result: .alreadyHandled)
                case .failed:
                    failPendingAdoption(uuid: uuid, reason: .failed, result: .failed)
                }
            case .active, .activeEndedByUser:
                return
            }
        } catch {
            log.info(category: "CallHost", message: "VoIP push \(uuid) failed account resolution: \(error)")
            failPendingAdoption(uuid: uuid, reason: .failed, result: .failed)
        }
    }
    
    /// Hands the call over to `CallService`, then replays the actions received during the adoption.
    private func finishPendingAdoption(uuid: UUID) {
        switch hostedCalls[uuid]?.phase {
        case let .adopting(pending):
            hostedCalls[uuid]?.phase = .active
            audioController.activateAudioSession()
            if let action = pending.pendingMute {
                performMuteAction(action)
            }
            if let action = pending.pendingAnswer {
                performAnswerAction(action)
            }
            pending.releaseKeepAlives()
            pending.finish(with: .adopted)
            
        case .adoptingBlocked:
            failPendingAdoption(uuid: uuid, reason: .failed, result: .alreadyHandled)
            
        case let .adoptingEndedByUser(pending):
            hostedCalls[uuid]?.phase = .activeEndedByUser
            endAdoptedCall(uuid: uuid)
            pending.releaseKeepAlives()
            pending.finish(with: .alreadyHandled)
            
        case .active, .activeEndedByUser, .none:
            // Given up during the adoption (e.g., CXProvider did reset); end only this call if still stored.
            endAdoptedCall(uuid: uuid)
        }
    }
    
    private func endAdoptedCall(uuid: UUID) {
        guard let service = activeService else {
            return
        }
        Task {
            _ = await service.performEndCall(id: uuid)
        }
    }
    
    private func failPendingAdoption(
        uuid: UUID,
        reason: CXCallEndedReason,
        result: VoIPAdoptionResult,
    ) {
        guard let hosted = hostedCalls[uuid], let pending = hosted.phase.pendingAdoption else {
            return
        }
        removeHostedCall(uuid: uuid)
        pending.resolutionTask?.cancel()
        pending.pendingAnswer?.fail()
        pending.pendingMute?.fail()
        if hosted.isReportedToCallKit {
            provider.reportCall(with: uuid, endedAt: nil, reason: reason)
        }
        pending.releaseKeepAlives()
        switch hosted.phase {
        case .adopting:
            pending.finish(with: result)
        case .adoptingEndedByUser, .adoptingBlocked, .active, .activeEndedByUser:
            // The call won't be adopted once it's declined, don't let WebSocket ring it again
            pending.finish(with: .alreadyHandled)
        }
    }
    
    private func awaitPendingEndCalls(excluding id: UUID) async {
        let tasks = endingCallTasks.compactMap { callID, task in
            callID == id ? nil : task
        }
        for task in tasks {
            await task.value
        }
    }
    
    private func performAnswerAction(_ action: CXAnswerCallAction) {
        guard let service = activeService else {
            action.fail()
            return
        }
        Task { @MainActor [weak self] in
            if let self {
                await self.awaitPendingEndCalls(excluding: action.callUUID)
            }
            let succeeded = await service.performAnswerCall(id: action.callUUID)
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
    
    private func performMuteAction(_ action: CXSetMutedCallAction) {
        guard let service = activeService else {
            action.fail()
            return
        }
        if service.performSetMuted(id: action.callUUID, isMuted: action.isMuted) {
            action.fulfill()
        } else {
            action.fail()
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
            if let existing = hostedCall(for: .group(conversationID: conversationID)) {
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
            if let existing = hostedCall(for: .peer(uuid)) {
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
            key: parsedPayload.key,
            metadata: metadata,
            phase: .adopting(adoption),
            isReportedToCallKit: true,
        )
        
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
                    guard let cxError = error as? CXErrorCodeIncomingCallError,
                          [.filteredByBlockList, .filteredByDoNotDisturb].contains(cxError.code),
                          let pending = self.hostedCalls[callUUID]?.phase.pendingAdoption
                    else {
                        self.failPendingAdoption(uuid: callUUID, reason: .failed, result: .failed)
                        return
                    }
                    let teardownKeepAlive = self.acquireCallTeardownKeepAlive(id: callUUID)
                    pending.releaseKeepAlives()
                    pending.activeCallKeepAlive = teardownKeepAlive
                    self.hostedCalls[callUUID]?.phase = .adoptingBlocked(pending, .callKitBlocked(error))
                }
                let pending = self.hostedCalls[callUUID]?.phase.pendingAdoption
                pending?.resolutionTask = Task { @MainActor [weak self] in
                    await self?.resolvePendingPush(uuid: callUUID)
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
                if hostedCalls[uuid]?.phase.pendingAdoption != nil {
                    failPendingAdoption(uuid: uuid, reason: .failed, result: .alreadyHandled)
                } else {
                    removeHostedCall(uuid: uuid)
                }
            }
            audioController.deactivateAudioSession()
            activeService?.handleSystemReset()
            refreshModeIfIdle()
        }
    }
    
    nonisolated func providerDidBegin(_ provider: CXProvider) {
        
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        MainActor.assumeIsolated {
            guard let service = activeService else {
                action.fail()
                return
            }
            Task { @MainActor [weak self] in
                if let self {
                    await self.awaitPendingEndCalls(excluding: action.callUUID)
                }
                let succeeded = await service.performStartCall(id: action.callUUID)
                if succeeded {
                    action.fulfill()
                } else {
                    action.fail()
                }
            }
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        MainActor.assumeIsolated {
            switch hostedCalls[action.callUUID]?.phase {
            case let .adopting(pending):
                pending.pendingAnswer?.fail()
                pending.pendingAnswer = action
            case .adoptingEndedByUser, .adoptingBlocked:
                action.fail()
            case .active, .activeEndedByUser, .none:
                performAnswerAction(action)
            }
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        MainActor.assumeIsolated {
            switch hostedCalls[action.callUUID]?.phase {
            case let .adopting(pending):
                pending.pendingAnswer?.fail()
                pending.pendingMute?.fulfill()
                pending.pendingAnswer = nil
                pending.pendingMute = nil
                hostedCalls[action.callUUID]?.phase = .adoptingEndedByUser(pending)
                hostedCalls[action.callUUID]?.isReportedToCallKit = false
                action.fulfill()
                return
            case .adoptingEndedByUser, .adoptingBlocked:
                action.fulfill()
                return
            case .active, .activeEndedByUser:
                hostedCalls[action.callUUID]?.phase = .activeEndedByUser
            case .none:
                break
            }
            guard let service = activeService else {
                action.fulfill()
                return
            }
            let callUUID = action.callUUID
            let isEndingActiveCall = service.activeCallUUID == callUUID
            let previousEndTask = endingCallTasks[callUUID]
            let task = Task { @MainActor [weak self] in
                await previousEndTask?.value
                let succeeded = await service.performEndCall(id: callUUID)
                guard succeeded else {
                    action.fail()
                    return
                }
                if isEndingActiveCall, let audioController = self?.audioController {
                    await audioController.disableRTCAudioForCallSwap()
                }
                action.fulfill()
            }
            endingCallTasks[callUUID] = task
            Task { @MainActor [weak self] in
                await task.value
                if self?.endingCallTasks[callUUID] == task {
                    self?.endingCallTasks.removeValue(forKey: callUUID)
                }
            }
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        MainActor.assumeIsolated {
            switch hostedCalls[action.callUUID]?.phase {
            case let .adopting(pending):
                pending.pendingMute?.fulfill()
                pending.pendingMute = action
            case .adoptingEndedByUser, .adoptingBlocked:
                action.fulfill()
            case .active, .activeEndedByUser, .none:
                performMuteAction(action)
            }
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated {
            sessionHost.logs.call.info(category: "CallHost", message: "Provider reports audio session is activated")
            audioController.handleProviderActivatedAudioSession(audioSession)
            activeService?.handleAudioSessionActivated()
        }
    }
    
    nonisolated func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated {
            sessionHost.logs.call.info(category: "CallHost", message: "Provider reports audio session is deactivated")
            audioController.handleProviderDeactivatedAudioSession(audioSession)
        }
    }
    
}
