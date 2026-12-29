import UIKit
import AVFoundation
import CallKit
import WebRTC
import MixinClient

@MainActor
final class CallService: NSObject {
    
    enum AudioOutput {
        case builtInReceiver
        case builtInSpeaker
        case other
    }
    
    static let didActivateCallNotification = Notification.Name("one.mixin.messenger.CallService.DidActivateCall")
    static let didDeactivateCallNotification = Notification.Name("one.mixin.messenger.CallService.DidDeactivateCall")
    static let audioOutputDidChangeNotification = Notification.Name("one.mixin.messenger.CallService.AudioOutputDidChange")
    static let callUserInfoKey = "call"
    
    private static let listPendingMessageDelay: Duration = .seconds(2)
    private static let voipTokenRemoveValue = "REMOVE"
    
    let client: MixinClient
    let membersManager: GroupCallMembersManager
    
    weak var screenLockManager: ScreenLockManager?
    
    var isWebRTCLogEnabled = false {
        didSet {
            guard isWebRTCLogEnabled != oldValue else {
                return
            }
            if isWebRTCLogEnabled {
                if rtcFileLogger == nil {
                    let directory = client.webRTCLogURL
                    try? FileManager.default.createDirectory(
                        at: directory,
                        withIntermediateDirectories: true,
                        attributes: nil,
                    )
                    RTCSetMinDebugLogLevel(.warning)
                    let logger = RTCFileLogger(
                        dirPath: directory.path,
                        maxFileSize: UInt(2 * bytesPerMegaByte),
                        rotationType: .typeApp,
                    )
                    logger.severity = .warning
                    logger.start()
                    rtcFileLogger = logger
                }
            } else {
                stopWebRTCFileLogger()
            }
        }
    }
    
    private(set) var isInterfaceMinimized = false
    private(set) var audioOutput: AudioOutput = .builtInReceiver
    
    // If PushKit is not registered, call notifications are delivered via UserNotification.
    // Record handled offer/invitation UUIDs here so NotificationManager suppresses duplicates.
    private(set) var handledUUIDs: Set<UUID> = []
    
    private(set) var calls: [UUID: Call] = [:]
    private(set) var activeCall: Call? {
        didSet {
            if let deactivatedCall = oldValue {
                NotificationCenter.default.post(
                    name: Self.didDeactivateCallNotification,
                    object: self,
                    userInfo: [Self.callUserInfoKey: deactivatedCall],
                )
            }
            if let call = activeCall {
                NotificationCenter.default.post(
                    name: Self.didActivateCallNotification,
                    object: self,
                    userInfo: [Self.callUserInfoKey: call],
                )
            }
        }
    }
    
    private(set) lazy var callKitAdapter = CallKitAdapter(service: self, provider: callHost.provider)
    
    var hasCall: Bool {
        activeCall != nil || !calls.isEmpty
    }
    
    private let callHost: CallHost
    private let ringtonePlayer = RingtonePlayer()
    
    private var adapter: (any CallAdapter)!
    private var generalAdapter: GeneralAdapter?
    private var rtcFileLogger: RTCFileLogger?
    private var viewController: CallViewController?
    private var currentUserItem: UserItem?
    private var isInvalidated = false
    
    // CallKit identifies each call with a unique UUID. Since group calls are unique per conversation,
    // map conversationID to call UUID here.
    private var groupCallUUIDs: [String: UUID] = [:]
    private var activeCallTokens: [UUID: ProcessKeepAliveToken] = [:]
    private var listPendingOfferTasks: [UUID: Task<Void, Never>] = [:]
    private var listPendingCandidates: [UUID: [IncomingCallSignal]] = [:]
    
    private var eventsTask: Task<Void, Never>?
    private var lifecycleTask: Task<Void, Never>?
    private var accountTask: Task<Void, Never>?
    private var voipTokenTask: Task<Void, Never>?
    private var pendingDrainTask: Task<Void, Never>?
    
    init(client: MixinClient, callHost: CallHost) {
        self.client = client
        self.callHost = callHost
        self.membersManager = GroupCallMembersManager(client: client)
        super.init()
        reloadCallAdapter()
        RTCAudioSession.sharedInstance().add(self)
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(callStateDidChange(_:)),
            name: Call.stateDidChangeNotification,
            object: nil,
        )
        center.addObserver(
            self,
            selector: #selector(callDidEnd(_:)),
            name: Call.didEndNotification,
            object: nil,
        )
        center.addObserver(
            self,
            selector: #selector(callDidUpdateLocalizedName(_:)),
            name: Call.localizedNameDidUpdateNotification,
            object: nil,
        )
        startSessionObservers()
        callHost.attach(service: self)
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    func invalidate() {
        guard !isInvalidated else {
            return
        }
        isInvalidated = true
        callHost.detach(service: self)
        RTCAudioSession.sharedInstance().remove(self)
        NotificationCenter.default.removeObserver(self)
        
        eventsTask?.cancel()
        eventsTask = nil
        lifecycleTask?.cancel()
        lifecycleTask = nil
        accountTask?.cancel()
        accountTask = nil
        voipTokenTask?.cancel()
        voipTokenTask = nil
        pendingDrainTask?.cancel()
        pendingDrainTask = nil
        for task in listPendingOfferTasks.values {
            task.cancel()
        }
        listPendingOfferTasks.removeAll()
        listPendingCandidates.removeAll()
        
        membersManager.invalidate()
        ringtonePlayer.stop()
        generalAdapter?.invalidate()
        stopWebRTCFileLogger()
        isWebRTCLogEnabled = false
        
        var allCalls = Array(calls.values)
        if let activeCall, !allCalls.contains(where: { $0.uuid == activeCall.uuid }) {
            allCalls.append(activeCall)
        }
        calls.removeAll()
        activeCall = nil
        groupCallUUIDs.removeAll()
        for call in allCalls {
            call.end(
                reason: .ended,
                by: .remote,
                sendSignal: false,
                recordHistory: false,
                completion: nil,
            )
            adapter.reportCall(call, endedByReason: .ended, side: .remote)
        }
        let tokens = activeCallTokens
        activeCallTokens.removeAll()
        for (uuid, token) in tokens {
            Task { [client] in
                await client.endCallMessaging(id: uuid)
                token.release()
            }
        }
        dismissCallingInterface()
        try? AudioSession.shared.deactivate(client: self, notifyOthersOnDeactivation: false)
    }
    
    func registerForPushKitNotificationsIfAvailable() {
        guard !isInvalidated else {
            return
        }
        reloadCallAdapter()
        callHost.registerPushKitIfAvailable()
    }
    
    func handleVoIPTokenStateChange(_ state: CallHost.VoIPTokenState) {
        guard !isInvalidated else {
            return
        }
        let tokenValue: String
        switch state {
        case .unknown:
            return
        case let .token(token):
            tokenValue = token
        case .remove:
            tokenValue = Self.voipTokenRemoveValue
        }
        uploadVoIPToken(tokenValue)
    }
    
    func handleCallNotificationTap() {
        guard !isInvalidated else {
            return
        }
        drainPendingCallSignals()
    }
    
    func minimizeIfThereIsAnActiveCall() {
        guard activeCall != nil, !isInterfaceMinimized else {
            return
        }
        setInterfaceMinimized(true, animated: true, completion: nil)
    }
    
    func attachCallInterfaceIfNeeded(to container: HomeContainerViewController) {
        guard let call = activeCall else {
            return
        }
        if isInterfaceMinimized {
            let min = container.minimizedCallViewController
            min.call = call
            min.setViewHidden(false)
        } else {
            showCallingInterface(call: call, animated: false)
        }
    }
    
    func peerCall(with uuid: UUID) -> PeerCall? {
        call(with: uuid) as? PeerCall
    }
    
    func groupCall(with conversationID: String) -> GroupCall? {
        guard let uuid = groupCallUUIDs[conversationID] else {
            return nil
        }
        if let call = call(with: uuid) as? GroupCall {
            return call
        } else {
            client.logs.call.warning(category: "CallService", message: "No group call with cid: \(conversationID), uuid: \(uuid)")
            return nil
        }
    }
    
    func reportDuplicateIncomingCall(_ call: Call, completion: @escaping () -> Void) {
        callKitAdapter.reportDuplicateIncomingCall(call, completion: completion)
    }
    
    func adoptIncomingVoIPCall(
        payload: CallHost.IncomingVoIPPayload,
        activeCallToken: ProcessKeepAliveToken?,
        bufferedActions: [CallHost.BufferedCallKitAction],
        isCancelledByEnd: Bool,
    ) async {
        guard !isInvalidated else {
            failAdoptedVoIPCall(
                uuid: payload.callUUID,
                token: activeCallToken,
                bufferedActions: bufferedActions,
                isCancelledByEnd: isCancelledByEnd,
                reason: .failed,
            )
            return
        }
        
        reloadCallAdapter()
        
        switch payload {
        case let .peer(uuid, userID, fullName):
            handledUUIDs.insert(uuid)
            let messageExists = (try? await client.messages.messageExists(id: uuid.uuidString.lowercased())) ?? false
            if messageExists {
                client.logs.call.info(category: "CallService", message: "VoIP peer call \(uuid.uuidString.lowercased()) already handled; ending")
                failAdoptedVoIPCall(
                    uuid: uuid,
                    token: activeCallToken,
                    bufferedActions: bufferedActions,
                    isCancelledByEnd: isCancelledByEnd,
                    reason: .unanswered,
                )
                return
            }
            if isCancelledByEnd {
                // User already declined on Lock Screen before account loaded.
                let call = IncomingPeerCall(
                    uuid: uuid,
                    client: client,
                    remoteUserID: userID,
                    remoteUsername: fullName,
                )
                if let activeCallToken {
                    activeCallTokens[uuid] = activeCallToken
                }
                await client.beginCallMessaging(id: uuid)
                call.end(
                    reason: .declined,
                    by: .local,
                    sendSignal: true,
                    recordHistory: true,
                    completion: nil,
                )
                return
            }
            let call: IncomingPeerCall
            if let user = try? await client.users.fetchItem(id: userID) {
                call = IncomingPeerCall(uuid: uuid, client: client, remoteUser: user)
            } else {
                call = IncomingPeerCall(
                    uuid: uuid,
                    client: client,
                    remoteUserID: userID,
                    remoteUsername: fullName,
                )
            }
            calls[uuid] = call
            if let activeCallToken {
                activeCallTokens[uuid] = activeCallToken
            }
            adapter.reportCall(call, callerNameUpdatedWith: call.localizedName)
            call.scheduleUnansweredTimer()
            await client.beginCallMessaging(id: uuid)
            drainPendingCallSignals()
            replayBufferedCallKitActions(bufferedActions)
            client.logs.call.info(category: "CallService", message: "Adopted VoIP peer call from: \(call.localizedName), uuid: \(call.uuidString)")
            
        case let .group(uuid, conversationID, inviterID, _):
            guard let conversation = try? await client.conversations.fetchItem(id: conversationID),
                  conversation.status != ConversationStatus.quit.rawValue
            else {
                client.logs.call.info(category: "CallService", message: "VoIP group call conversation missing or quit: \(conversationID)")
                failAdoptedVoIPCall(
                    uuid: uuid,
                    token: activeCallToken,
                    bufferedActions: bufferedActions,
                    isCancelledByEnd: isCancelledByEnd,
                    reason: .failed,
                )
                return
            }
            let inviters: [UserItem]
            if let inviter = try? await client.users.fetchItem(id: inviterID) {
                inviters = [inviter]
            } else {
                inviters = []
            }
            if isCancelledByEnd {
                let call = GroupCall(
                    uuid: uuid,
                    client: client,
                    membersManager: membersManager,
                    conversation: conversation,
                    currentUser: currentUserItem,
                    isOutgoing: false,
                    inviters: inviters,
                    invitees: [],
                )
                if let activeCallToken {
                    activeCallTokens[uuid] = activeCallToken
                }
                await client.beginCallMessaging(id: uuid)
                call.end(
                    reason: .declined,
                    by: .local,
                    sendSignal: true,
                    recordHistory: true,
                    completion: nil,
                )
                return
            }
            let call = GroupCall(
                uuid: uuid,
                client: client,
                membersManager: membersManager,
                conversation: conversation,
                currentUser: currentUserItem,
                isOutgoing: false,
                inviters: inviters,
                invitees: [],
            )
            groupCallUUIDs[conversationID] = uuid
            calls[uuid] = call
            if let activeCallToken {
                activeCallTokens[uuid] = activeCallToken
            }
            adapter.reportCall(call, callerNameUpdatedWith: call.localizedName)
            call.scheduleUnansweredTimer()
            await client.beginCallMessaging(id: uuid)
            drainPendingCallSignals()
            replayBufferedCallKitActions(bufferedActions)
            client.logs.call.info(category: "CallService", message: "Adopted VoIP group call for cid: \(conversationID), uuid: \(call.uuidString)")
        }
    }
    
    private func failAdoptedVoIPCall(
        uuid: UUID,
        token: ProcessKeepAliveToken?,
        bufferedActions: [CallHost.BufferedCallKitAction],
        isCancelledByEnd: Bool,
        reason: CXCallEndedReason,
    ) {
        for buffered in bufferedActions {
            switch buffered {
            case let .answer(action):
                action.fail()
            case let .setMuted(action):
                action.fail()
            }
        }
        if !isCancelledByEnd {
            callHost.provider.reportCall(with: uuid, endedAt: nil, reason: reason)
        }
        token?.release()
    }
    
    private func replayBufferedCallKitActions(_ actions: [CallHost.BufferedCallKitAction]) {
        for buffered in actions {
            switch buffered {
            case let .answer(action):
                callKitAdapter.perform(answerAction: action)
            case let .setMuted(action):
                callKitAdapter.perform(setMutedAction: action)
            }
        }
    }
    
}

// MARK: - Session Observers & VoIP Token Sync
extension CallService {
    
    private func startSessionObservers() {
        let client = self.client
        
        Task { [weak self, client] in
            await client.setQueuedWebRTCSignalPolicy { [weak self] category in
                switch category {
                case .webRTCAudioOffer, .webRTCAudioAnswer, .webRTCICECandidate:
                    await MainActor.run { [weak self] in
                        self?.hasCall ?? false
                    }
                default:
                    true
                }
            }
        }
        
        accountTask = Task { @MainActor [weak self, client] in
            for await account in await client.accountUpdates() {
                guard let self, !Task.isCancelled, !self.isInvalidated else {
                    return
                }
                self.currentUserItem = UserItem.createUser(
                    userId: account.userID,
                    fullName: account.fullName,
                    identityNumber: account.identityNumber,
                    avatarUrl: account.avatarURL,
                    appId: nil,
                    membership: account.userMembership,
                )
            }
        }
        
        eventsTask = Task { @MainActor [weak self, client] in
            for await event in await client.events() {
                guard let self, !Task.isCancelled, !self.isInvalidated else {
                    return
                }
                switch event {
                case let .callSignalReceived(signal):
                    await self.handleIncomingSignal(signal)
                case let .senderKeyChanged(conversationID, userID, sessionID):
                    if let call = self.groupCall(with: conversationID) {
                        call.handleSenderKeyChanged(userID: userID, sessionID: sessionID)
                    }
                case let .groupParticipantsChanged(conversationID):
                    self.membersManager.handleParticipantsChanged(conversationID: conversationID)
                default:
                    break
                }
            }
        }
        
        lifecycleTask = Task { @MainActor [weak self, client] in
            for await event in await client.lifecycleEvents() {
                guard let self, !Task.isCancelled, !self.isInvalidated else {
                    return
                }
                switch event {
                case .didResumeAccess:
                    self.drainPendingCallSignals()
                case .clockSkewDetected:
                    for task in self.listPendingOfferTasks.values {
                        task.cancel()
                    }
                    self.listPendingOfferTasks.removeAll()
                    self.listPendingCandidates.removeAll()
                    for call in Set(self.calls.values).union(self.activeCall.map { [$0] } ?? []) {
                        call.end(
                            reason: .failed,
                            by: .local,
                            sendSignal: false,
                            recordHistory: true,
                            completion: nil,
                        )
                    }
                case .invalidated:
                    break
                }
            }
        }
        
        drainPendingCallSignals()
    }
    
    private func drainPendingCallSignals() {
        pendingDrainTask?.cancel()
        let client = self.client
        pendingDrainTask = Task { @MainActor [weak self] in
            do {
                _ = try await client.drainPendingCallSignals(
                    callTimeout: Call.timeoutInterval,
                    now: Date(),
                )
            } catch {
                guard let self, !self.isInvalidated else {
                    return
                }
                if !MixinClientError.isLifecycleInterruption(error),
                   (error as? MixinClientError) != .migrationRequiredInMainApp
                {
                    client.logs.call.error(category: "CallService", message: "Failed to drain pending call signals: \(error)")
                }
            }
        }
    }
    
    private func uploadVoIPToken(_ tokenValue: String) {
        voipTokenTask?.cancel()
        let client = self.client
        voipTokenTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, !self.isInvalidated else {
                    return
                }
                do {
                    _ = try await client.http.updateSession(
                        notificationToken: nil,
                        voipToken: tokenValue,
                        deviceCheckToken: nil,
                    )
                    if tokenValue == Self.voipTokenRemoveValue {
                        client.logs.call.info(category: "CallService", message: "PushKit invalidated")
                    } else {
                        client.logs.call.info(category: "CallService", message: "PushKit registered")
                    }
                    return
                } catch {
                    if MixinClientError.isLifecycleInterruption(error) {
                        return
                    }
                    do {
                        try await Task.sleep(for: .seconds(5))
                    } catch {
                        return
                    }
                }
            }
        }
    }
    
    private func stopWebRTCFileLogger() {
        if let logger = rtcFileLogger {
            RTCSetMinDebugLogLevel(.none)
            logger.stop()
            rtcFileLogger = nil
        }
    }
    
}

// MARK: - AudioSessionClient
extension CallService: AudioSessionClient {
    
    nonisolated var priority: AudioSessionClientPriority {
        .voiceCall
    }
    
}

// MARK: - RTCAudioSessionDelegate
extension CallService: RTCAudioSessionDelegate {
    
    nonisolated func audioSessionDidChangeRoute(
        _ session: RTCAudioSession,
        reason: AVAudioSession.RouteChangeReason,
        previousRoute: AVAudioSessionRouteDescription,
    ) {
        let currentPorts = session.currentRoute.outputs.map(\.portType)
        let newOutput: AudioOutput
        if currentPorts.contains(.builtInSpeaker) {
            newOutput = .builtInSpeaker
        } else if currentPorts.contains(.builtInReceiver) {
            newOutput = .builtInReceiver
        } else {
            newOutput = .other
        }
        Task { @MainActor [weak self] in
            guard let self, !self.isInvalidated, self.audioOutput != newOutput else {
                return
            }
            self.audioOutput = newOutput
            NotificationCenter.default.post(name: Self.audioOutputDidChangeNotification, object: self)
        }
    }
    
}

// MARK: - UI Interface
extension CallService {
    
    func alert(error: any Error) {
        let content: String
        if let error = error as? CallError {
            content = error.alertContent
        } else {
            content = R.string.localizable.call_failed()
        }
        guard let scene = UIApplication.shared.firstWindowScene,
              let controller = scene.keyWindow?.rootViewController
        else {
            return
        }
        switch error {
        case CallError.microphonePermissionDenied:
            controller.alertSettings(content)
        default:
            controller.alert(content)
        }
    }
    
    func showJoinGroupCallConfirmation(conversation: ConversationItem, memberIDs ids: [String]) {
        let controller = GroupCallConfirmationViewController(conversation: conversation, service: self)
        controller.loadMembers(with: ids)
        addViewControllerAsContainersChildIfNeeded(controller)
        UIView.performWithoutAnimation(controller.view.layoutIfNeeded)
        controller.showContentViewIfNeeded(animated: true)
    }
    
    func setInterfaceMinimized(_ minimized: Bool, animated: Bool, completion: (() -> Void)?) {
        guard isInterfaceMinimized != minimized else {
            return
        }
        isInterfaceMinimized = minimized
        guard let min = UIApplication.shared.homeContainerViewController?.minimizedCallViewController else {
            return
        }
        guard let max = viewController else {
            return
        }
        let duration: TimeInterval = 0.3
        let updateViews: () -> Void
        let animationCompletion: (Bool) -> Void
        if minimized {
            min.call = activeCall
            min.setViewHidden(true)
            updateViews = {
                max.hideContentView(completion: nil)
                min.setViewHidden(false)
            }
            animationCompletion = { _ in
                if self.isInterfaceMinimized {
                    self.removeViewControllerAsContainersChildIfNeeded(max)
                }
                completion?()
            }
        } else {
            addViewControllerAsContainersChildIfNeeded(max)
            updateViews = {
                min.setViewHidden(true)
                max.showContentViewIfNeeded(animated: true)
            }
            animationCompletion = { _ in
                min.call = nil
                completion?()
            }
        }
        if animated {
            UIView.animate(
                withDuration: duration,
                animations: updateViews,
                completion: animationCompletion,
            )
        } else {
            UIView.performWithoutAnimation {
                updateViews()
                animationCompletion(true)
            }
        }
        client.logs.call.info(category: "CallService", message: "Interface minimized: \(minimized)")
    }
    
    func showCallingInterface(call: Call, animated: Bool) {
        let viewController: CallViewController
        if let controller = self.viewController {
            viewController = controller
        } else {
            viewController = CallViewController(service: self)
            viewController.loadViewIfNeeded()
            self.viewController = viewController
        }
        addViewControllerAsContainersChildIfNeeded(viewController)
        UIView.performWithoutAnimation {
            viewController.reload(call: call)
            viewController.view.layoutIfNeeded()
        }
        viewController.showContentViewIfNeeded(animated: animated)
        isInterfaceMinimized = false
    }
    
    func dismissCallingInterface() {
        func showLockScreenIfNeeded() {
            if let manager = screenLockManager,
               !manager.isLastAuthenticationStillValid,
               manager.needsBiometricAuthentication
            {
                manager.showUnlockScreenView()
            }
        }
        showLockScreenIfNeeded()
        viewController?.disableConnectionDurationTimer()
        viewController?.hideContentView { [weak self] in
            guard let self, self.activeCall == nil else {
                return
            }
            if let viewController = self.viewController {
                self.removeViewControllerAsContainersChildIfNeeded(viewController)
                self.viewController = nil
            }
            showLockScreenIfNeeded()
        }
        if let mini = UIApplication.shared.homeContainerViewController?.minimizedCallViewControllerIfLoaded {
            mini.setViewHidden(true)
            mini.updateViewSize()
            mini.panningController.placeViewNextToLastOverlayOrTopRight()
            client.logs.call.info(category: "CallService", message: "Minimized call view dismissed")
        }
    }
    
    func addViewControllerAsContainersChildIfNeeded(_ viewController: CallViewController) {
        guard let container = UIApplication.shared.homeContainerViewController else {
            return
        }
        guard viewController.parent == nil else {
            return
        }
        container.addChild(viewController)
        container.view.addSubview(viewController.view)
        viewController.view.snp.makeEdgesEqualToSuperview()
        viewController.didMove(toParent: container)
    }
    
    func removeViewControllerAsContainersChildIfNeeded(_ viewController: CallViewController) {
        guard viewController.parent != nil else {
            return
        }
        viewController.willMove(toParent: nil)
        viewController.view.removeFromSuperview()
        viewController.removeFromParent()
    }
    
}

// MARK: - Calling Interface
extension CallService {
    
    func makePeerCall(with remoteUser: UserItem) {
        let call = OutgoingPeerCall(
            uuid: UUID(),
            client: client,
            remoteUser: remoteUser,
        )
        makeCall(call)
    }
    
    func makeGroupCall(conversation: ConversationItem, invitees: [UserItem]) {
        client.logs.call.info(category: "CallService", message: "New group call from user action")
        let call = GroupCall(
            uuid: UUID(),
            client: client,
            membersManager: membersManager,
            conversation: conversation,
            currentUser: currentUserItem,
            isOutgoing: true,
            inviters: [],
            invitees: invitees,
        )
        makeCall(call)
    }
    
    func requestAnswerCall(with uuid: UUID) {
        guard let call = call(with: uuid) else {
            dismissCallingInterface()
            return
        }
        adapter.requestAnswerCall(call) { [weak self] error in
            guard let self, let error else {
                return
            }
            self.dismissCallingInterface()
            self.client.logs.call.error(category: "CallService", message: "Request answer call failed: \(error)")
        }
    }
    
    func requestSetMute(with uuid: UUID, muted: Bool, completion: @escaping Call.Completion) {
        guard let call = call(with: uuid) else {
            completion(CallError.missingCall(uuid: uuid))
            return
        }
        adapter.requestSetMute(call, muted: muted) { error in
            completion(error)
        }
    }
    
    func requestEndCall(with uuid: UUID) {
        guard let call = call(with: uuid) else {
            dismissCallingInterface()
            return
        }
        client.logs.call.info(category: "CallService", message: "Request end call: \(call.uuidString)")
        adapter.requestEndCall(call) { [weak self] error in
            guard let self, let error else {
                return
            }
            self.dismissCallingInterface()
            self.client.logs.call.error(category: "CallService", message: "Request end call failed: \(error)")
        }
    }
    
    func setAudioOutput(_ output: AudioOutput) {
        let logger = client.logs.call
        RTCDispatcher.dispatchAsync(on: .typeAudioSession) { [weak self] in
            let session = RTCAudioSession.sharedInstance()
            guard session.isActive else {
                return
            }
            session.lockForConfiguration()
            defer {
                session.unlockForConfiguration()
            }
            do {
                switch output {
                case .builtInReceiver, .other:
                    try session.overrideOutputAudioPort(.none)
                case .builtInSpeaker:
                    try session.overrideOutputAudioPort(.speaker)
                }
                Task { @MainActor [weak self] in
                    guard let self, !self.isInvalidated else {
                        return
                    }
                    self.audioOutput = output
                    NotificationCenter.default.post(name: Self.audioOutputDidChangeNotification, object: self)
                }
            } catch {
                logger.error(category: "CallService", message: "RTCAudioSession failed to update config: \(error)")
            }
        }
    }
    
}

// MARK: - CallAdapter Callback
extension CallService {
    
    func performStartCall(uuid: UUID, completion: @escaping Call.Completion) {
        client.logs.call.info(category: "CallService", message: "Perform start call: \(uuid)")
        guard let call = call(with: uuid) else {
            completion(CallError.missingCall(uuid: uuid))
            client.logs.call.error(category: "CallService", message: "Missing call with: \(uuid) in performStartCall")
            return
        }
        if let call = call as? OutgoingPeerCall {
            adapter.reportCall(call, callerNameUpdatedWith: call.localizedName)
            call.sendOffer(completion: completion)
            showCallingInterface(call: call, animated: true)
        } else if let call = call as? GroupCall {
            groupCallUUIDs[call.conversationId] = uuid
            call.connect(isRestarting: false, completion: completion)
            showCallingInterface(call: call, animated: true)
        } else {
            completion(CallError.inconsistentCallStarted)
            client.logs.call.error(category: "CallService", message: "Call cannot be started: \(call)")
        }
    }
    
    func performAnswerCall(uuid: UUID, completion: @escaping Call.Completion) {
        client.logs.call.info(category: "CallService", message: "Perform answer call: \(uuid)")
        guard let call = calls[uuid] else {
            completion(CallError.missingCall(uuid: uuid))
            client.logs.call.error(category: "CallService", message: "Missing call with: \(uuid) in performAnswerCall")
            return
        }
        calls.removeValue(forKey: uuid)
        activeCall = call
        if let call = call as? IncomingPeerCall {
            call.requestAnswer(completion: completion)
            showCallingInterface(call: call, animated: true)
        } else if let call = call as? GroupCall {
            call.connect(isRestarting: false, completion: completion)
            showCallingInterface(call: call, animated: true)
        } else {
            completion(CallError.inconsistentCallAnswered)
            client.logs.call.error(category: "CallService", message: "Call cannot be answered: \(call)")
        }
    }
    
    func performEndCall(uuid: UUID, completion: @escaping Call.Completion) {
        client.logs.call.info(category: "CallService", message: "Perform end call: \(uuid)")
        guard let call = call(with: uuid) else {
            completion(CallError.missingCall(uuid: uuid))
            client.logs.call.error(category: "CallService", message: "Missing call with: \(uuid) in performEndCall")
            return
        }
        let reason: Call.EndedReason = switch call.state {
        case .incoming:
            .declined
        case .outgoing:
            .cancelled
        default:
            .ended
        }
        call.end(
            reason: reason,
            by: .local,
            sendSignal: true,
            recordHistory: true,
        ) {
            completion(nil)
        }
    }
    
    /// Returns nil on success, error on failure.
    func performSetMute(uuid: UUID, muted: Bool) -> (any Error)? {
        if let call = call(with: uuid) {
            call.isMuted = muted
            return nil
        } else {
            return CallError.missingCall(uuid: uuid)
        }
    }
    
    func audioSessionDidActivated(_ audioSession: AVAudioSession) {
        if let call = activeCall as? PeerCall, call.state == .outgoing {
            ringtonePlayer.play(ringtone: .outgoing)
        }
    }
    
}

// MARK: - Outgoing Call Setup
extension CallService {
    
    private func makeCall(_ call: Call) {
        guard !isInvalidated else {
            return
        }
        Task { @MainActor [weak self] in
            guard let self, !self.isInvalidated else {
                return
            }
            guard await self.client.connectionState == .connected else {
                self.alert(error: CallError.networkFailure)
                return
            }
            guard !self.hasCall else {
                self.alert(error: CallError.busy)
                return
            }
            let isGranted = await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
            guard !self.isInvalidated else {
                return
            }
            guard isGranted else {
                self.alert(error: CallError.microphonePermissionDenied)
                return
            }
            guard !self.hasCall else {
                self.alert(error: CallError.busy)
                return
            }
            self.reloadCallAdapter()
            self.callHost.registerPushKitIfAvailable()
            self.client.logs.call.info(category: "CallService", message: "Call started with UUID: \(call.uuid)")
            if let confirmation = UIApplication.shared.homeContainerViewController?.children.compactMap({ $0 as? GroupCallConfirmationViewController }).first {
                self.removeViewControllerAsContainersChildIfNeeded(confirmation)
                self.showCallingInterface(call: call, animated: false)
            }
            try? AudioSession.shared.activate(client: self)
            if let token = self.callHost.acquireKeepAlive(.activeCall(call.uuid)) {
                self.activeCallTokens[call.uuid] = token
            }
            await self.client.beginCallMessaging(id: call.uuid)
            // CallKit completion may run before or after CXStartCallAction is invoked.
            // Store the call in `calls` first so `performStartCall(uuid:)` always finds it.
            self.calls[call.uuid] = call
            self.adapter.requestStartCall(call) { [weak self] error in
                guard let self else {
                    return
                }
                self.calls[call.uuid] = nil
                if let error {
                    self.alert(error: error)
                    self.client.logs.call.warning(category: "CallService", message: "Adapter reports error on start call: \(error)")
                    self.releaseCallKeepAlive(uuid: call.uuid)
                    if !self.hasCall {
                        try? AudioSession.shared.deactivate(client: self, notifyOthersOnDeactivation: false)
                    }
                } else {
                    self.activeCall = call
                }
            }
        }
    }
    
}

// MARK: - Call Update Handlers
extension CallService {
    
    @objc private func callStateDidChange(_ notification: Notification) {
        guard let call = notification.object as? Call,
              let oldState = notification.userInfo?[Call.UserInfoKey.oldState] as? Call.State
        else {
            return
        }
        switch call.state {
        case .incoming, .outgoing, .restarting:
            break
        case .connecting:
            ringtonePlayer.stop()
            if call is OutgoingPeerCall {
                adapter.reportOutgoingCallStartedConnecting(call)
            }
        case .connected:
            let justConnected = oldState == .connecting
            if justConnected {
                Vibrator.vibrateOnce()
            }
            if call is OutgoingPeerCall {
                adapter.reportOutgoingCallConnected(call)
            }
        case .disconnecting:
            ringtonePlayer.stop()
        }
    }
    
    @objc private func callDidEnd(_ notification: Notification) {
        guard let call = notification.object as? Call,
              let reason = notification.userInfo?[Call.UserInfoKey.endedReason] as? Call.EndedReason,
              let side = notification.userInfo?[Call.UserInfoKey.endedSide] as? Call.EndedSide
        else {
            return
        }
        if activeCall == call {
            activeCall = nil
        }
        calls.removeValue(forKey: call.uuid)
        if let groupCall = call as? GroupCall, groupCallUUIDs[groupCall.conversationId] == call.uuid {
            groupCallUUIDs.removeValue(forKey: groupCall.conversationId)
        }
        adapter.reportCall(call, endedByReason: reason, side: side)
        releaseCallKeepAlive(uuid: call.uuid)
        if !hasCall {
            dismissCallingInterface()
            isInterfaceMinimized = false
            reloadCallAdapter()
            try? AudioSession.shared.deactivate(client: self, notifyOthersOnDeactivation: false)
        }
    }
    
    @objc private func callDidUpdateLocalizedName(_ notification: Notification) {
        guard let call = notification.object as? Call else {
            return
        }
        adapter.reportCall(call, callerNameUpdatedWith: call.localizedName)
    }
    
}

// MARK: - Incoming Signal Dispatch
extension CallService {
    
    private func handleIncomingSignal(_ signal: IncomingCallSignal) async {
        let isListPendingMessage = signal.source == BlazeMessage.Action.listPendingMessages.rawValue
        let createdAt = Date(rfc3339: signal.createdAt)
        let isTimedOut = createdAt.map({ -$0.timeIntervalSinceNow >= Call.timeoutInterval }) ?? true
        let isEndedByPush = await isCallEndedByPendingPush(signal: signal)
        guard !isInvalidated else {
            return
        }
        
        switch signal.category {
        case .webRTCAudioOffer:
            guard !isEndedByPush else {
                client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Drop the offer, call has ended")
                return
            }
            guard let uuid = UUID(uuidString: signal.messageID) else {
                client.logs.call.error(category: "CallService", message: "Offer with invalid UUID: \(signal.messageID)")
                return
            }
            handledUUIDs.insert(uuid)
            let isCallRinging = call(with: uuid) != nil
            if isListPendingMessage && !isCallRinging {
                if isTimedOut {
                    client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Offer from LIST_PENDING is timed out")
                    let draft = LocalCallHistoryDraft(
                        messageID: signal.messageID,
                        conversationID: signal.conversationID,
                        userID: signal.userID,
                        category: .webRTCAudioCancel,
                        mediaDuration: 0,
                        status: .delivered,
                        quoteMessageID: nil,
                        createdAt: createdAt == nil ? Date().rfc3339String() : signal.createdAt,
                        isDisappearing: false,
                    )
                    _ = try? await client.recordCallHistoryMessage(draft)
                } else {
                    listPendingOfferTasks[uuid]?.cancel()
                    listPendingOfferTasks[uuid] = Task { @MainActor [weak self] in
                        do {
                            try await Task.sleep(for: Self.listPendingMessageDelay)
                        } catch {
                            return
                        }
                        guard let self, !self.isInvalidated else {
                            return
                        }
                        self.client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Wakes from listPendingOfferTasks")
                        self.listPendingOfferTasks.removeValue(forKey: uuid)
                        await self.handleOffer(signal: signal, uuid: uuid)
                        if let candidates = self.listPendingCandidates.removeValue(forKey: uuid) {
                            self.client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] \(candidates.count) candidates wakes from listPendingCandidates")
                            for candidate in candidates {
                                self.handleCandidate(callUUID: uuid, signal: candidate)
                            }
                        } else {
                            self.client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] No candidates wakes from listPendingCandidates")
                        }
                    }
                    client.logs.call.info(category: "CallService", message: "[\(signal.messageID)] Outdated offer from LIST_PENDING is saved")
                }
            } else {
                await handleOffer(signal: signal, uuid: uuid)
            }
            
        case .webRTCAudioAnswer:
            handleAnswer(signal: signal)
            
        case .webRTCAudioCancel, .webRTCAudioDecline, .webRTCAudioBusy, .webRTCAudioFailed, .webRTCAudioEnd:
            guard let callUUID = UUID(uuidString: signal.quoteMessageID) else {
                client.logs.call.error(category: "CallService", message: "End with invalid UUID: \(signal.messageID)")
                return
            }
            if let pendingTask = listPendingOfferTasks.removeValue(forKey: callUUID) {
                pendingTask.cancel()
                listPendingCandidates.removeValue(forKey: callUUID)
                let draft = LocalCallHistoryDraft(
                    messageID: signal.quoteMessageID,
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: signal.category,
                    mediaDuration: 0,
                    status: .delivered,
                    quoteMessageID: nil,
                    createdAt: signal.createdAt,
                    isDisappearing: false,
                )
                _ = try? await client.recordCallHistoryMessage(draft)
                client.logs.call.info(category: "CallService", message: "[\(signal.quoteMessageID)] Removed from listPendingOfferTasks due to: \(signal.category)")
            } else {
                handlePeerCallEnd(uuid: callUUID, category: signal.category, signal: signal)
            }
            
        case .webRTCICECandidate:
            guard let callUUID = UUID(uuidString: signal.quoteMessageID) else {
                client.logs.call.error(category: "CallService", message: "Candidate with invalid UUID: \(signal.messageID)")
                return
            }
            if listPendingOfferTasks[callUUID] != nil {
                var candidates = listPendingCandidates[callUUID] ?? []
                candidates.append(signal)
                listPendingCandidates[callUUID] = candidates
                client.logs.call.info(category: "CallService", message: "[\(signal.quoteMessageID)] Candidate is saved")
            } else {
                handleCandidate(callUUID: callUUID, signal: signal)
            }
            
        case .krakenPublish:
            handlePublish(signal: signal)
            
        case .krakenInvite:
            guard !isEndedByPush else {
                client.logs.call.info(category: "CallService", message: "[\(signal.conversationID)] Drop the invitation, call has ended")
                return
            }
            if isListPendingMessage && isTimedOut {
                let draft = LocalCallHistoryDraft(
                    messageID: UUID().uuidString.lowercased(),
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: .krakenInvite,
                    mediaDuration: nil,
                    status: .read,
                    quoteMessageID: nil,
                    createdAt: createdAt == nil ? Date().rfc3339String() : signal.createdAt,
                    isDisappearing: false,
                )
                _ = try? await client.recordCallHistoryMessage(draft)
                client.logs.call.info(category: "CallService", message: "[\(signal.conversationID)] Outdated invitation is saved to db")
            } else {
                await handleInvitation(signal: signal)
            }
            
        case .krakenEnd:
            handleKrakenEnd(signal: signal)
            
        case .krakenCancel:
            handleKrakenCancel(signal: signal)
            
        case .krakenDecline:
            handleKrakenDecline(signal: signal)
            
        default:
            client.logs.call.error(category: "CallService", message: "Unhandled category: \(signal.category)")
        }
    }
    
    /// Waits for the push of the same call, if there's any being processed.
    /// - Returns: Whether the push has been handled without leaving a call, e.g. it's declined by the user.
    private func isCallEndedByPendingPush(signal: IncomingCallSignal) async -> Bool {
        switch signal.category {
        case .krakenPublish, .krakenInvite, .krakenEnd, .krakenCancel, .krakenDecline:
            let isHandled = await callHost.waitForPendingPush { payload in
                switch payload {
                case let .group(_, conversationID, _, _):
                    conversationID == signal.conversationID
                case .peer:
                    false
                }
            }
            return isHandled && groupCall(with: signal.conversationID) == nil
        default:
            let id = signal.category == .webRTCAudioOffer ? signal.messageID : signal.quoteMessageID
            guard let callUUID = UUID(uuidString: id) else {
                return false
            }
            let isHandled = await callHost.waitForPendingPush { payload in
                switch payload {
                case let .peer(uuid, _, _):
                    uuid == callUUID
                case .group:
                    false
                }
            }
            return isHandled && call(with: callUUID) == nil
        }
    }
    
}

// MARK: - Peer Call Handlers
extension CallService {
    
    private func handleOffer(signal: IncomingCallSignal, uuid: UUID) async {
        guard let user = try? await client.users.fetchItem(id: signal.userID) else {
            client.logs.call.error(category: "CallService", message: "Offer with non-existent user id: \(signal.userID)")
            return
        }
        guard !isInvalidated else {
            return
        }
        guard let sdpString = signal.decodedContent,
              let sdp = RTCSessionDescription(jsonString: sdpString)
        else {
            client.logs.call.error(category: "CallService", message: "Offer with invalid content: \(signal.blazeData.dataBase64)")
            return
        }
        if signal.quoteMessageID.isEmpty {
            // The push may have arrived during the fetch above. Don't suspend between this and storing the call.
            guard await !isCallEndedByPendingPush(signal: signal), !isInvalidated else {
                return
            }
            let call: IncomingPeerCall
            let reportNewIncomingCall: Bool
            if let existing = self.call(with: uuid) as? IncomingPeerCall {
                existing.remoteUser = user
                call = existing
                reportNewIncomingCall = false
            } else {
                let newCall = IncomingPeerCall(uuid: uuid, client: client, remoteUser: user)
                calls[uuid] = newCall
                if activeCallTokens[uuid] == nil, let token = callHost.acquireKeepAlive(.activeCall(uuid)) {
                    activeCallTokens[uuid] = token
                }
                await client.beginCallMessaging(id: uuid)
                call = newCall
                reportNewIncomingCall = true
            }
            client.logs.call.info(category: "CallService", message: "New incoming peer call from: \(user.fullName), uuid: \(call.uuidString)")
            try? AudioSession.shared.activate(client: self)
            call.takeRemoteSDP(sdp) { [weak self] error in
                guard let self else {
                    return
                }
                if let error {
                    call.end(
                        reason: .failed,
                        by: .local,
                        sendSignal: true,
                        recordHistory: true,
                        completion: nil,
                    )
                    self.client.logs.call.error(category: "CallService", message: "Failed to take remote SDP from offer: \(error)")
                } else if reportNewIncomingCall {
                    self.adapter.reportNewIncomingCall(call) { [weak self] error in
                        guard let error else {
                            return
                        }
                        let reason = Call.EndedReason(error: error)
                        call.end(
                            reason: reason,
                            by: .local,
                            sendSignal: true,
                            recordHistory: true,
                            completion: nil,
                        )
                        self?.client.logs.call.info(category: "CallService", message: "Incoming call is blocked by adapter: \(error)")
                    }
                }
            }
        } else {
            guard let restartUUID = UUID(uuidString: signal.quoteMessageID) else {
                client.logs.call.error(category: "CallService", message: "Restart offer with invalid UUID: \(signal.quoteMessageID)")
                return
            }
            guard let call = activeCall as? IncomingPeerCall, call.uuid == restartUUID else {
                client.logs.call.info(category: "CallService", message: "No corresponding call with: \(signal.quoteMessageID), drop the restart offer")
                return
            }
            client.logs.call.info(category: "CallService", message: "Got restart offer for: \(call.uuidString)")
            call.takeRemoteSDP(sdp) { [weak self] error in
                guard let error else {
                    return
                }
                self?.client.logs.call.error(category: "CallService", message: "Failed to restart call: \(call.uuidString), reason: \(error)")
                call.end(
                    reason: .failed,
                    by: .local,
                    sendSignal: true,
                    recordHistory: true,
                    completion: nil,
                )
            }
        }
    }
    
    private func handleAnswer(signal: IncomingCallSignal) {
        guard let uuid = UUID(uuidString: signal.quoteMessageID) else {
            client.logs.call.error(category: "CallService", message: "Answer with invalid UUID: \(signal.messageID)")
            return
        }
        guard let sdpString = signal.decodedContent,
              let sdp = RTCSessionDescription(jsonString: sdpString)
        else {
            client.logs.call.error(category: "CallService", message: "Answer with invalid content: \(signal.blazeData.dataBase64)")
            return
        }
        guard let call = call(with: uuid) as? OutgoingPeerCall else {
            client.logs.call.info(category: "CallService", message: "Got answer without corresponding call: \(signal.quoteMessageID)")
            return
        }
        call.takeRemoteAnswer(sdp: sdp) { [weak self] error in
            guard let error else {
                return
            }
            call.end(
                reason: .failed,
                by: .local,
                sendSignal: true,
                recordHistory: true,
                completion: nil,
            )
            self?.client.logs.call.error(category: "CallService", message: "Failed to take remote SDP from answer: \(error)")
        }
    }
    
    private func handlePeerCallEnd(uuid: UUID, category: MessageCategory, signal: IncomingCallSignal) {
        let reason: Call.EndedReason
        switch category {
        case .webRTCAudioCancel:
            reason = .cancelled
        case .webRTCAudioDecline:
            reason = .declined
        case .webRTCAudioBusy:
            reason = .busy
        case .webRTCAudioFailed:
            reason = .failed
        case .webRTCAudioEnd:
            reason = .ended
        default:
            client.logs.call.info(category: "CallService", message: "Invalid end call category: \(category)")
            return
        }
        guard let call = call(with: uuid) as? PeerCall else {
            client.logs.call.info(category: "CallService", message: "Got \(category) without corresponding call: \(signal.quoteMessageID)")
            return
        }
        call.end(
            reason: reason,
            by: .remote,
            sendSignal: false,
            recordHistory: true,
            completion: nil,
        )
    }
    
    private func handleCandidate(callUUID: UUID, signal: IncomingCallSignal) {
        guard let candidatesString = signal.decodedContent else {
            client.logs.call.error(category: "CallService", message: "Candidate with invalid content: \(signal.blazeData.dataBase64)")
            return
        }
        let newCandidates = [RTCIceCandidate](jsonString: candidatesString)
        guard !newCandidates.isEmpty else {
            client.logs.call.error(category: "CallService", message: "Got empty candidates for: \(callUUID)")
            return
        }
        guard let call = call(with: callUUID) as? PeerCall else {
            client.logs.call.info(category: "CallService", message: "Got candidate without corresponding call: \(signal.quoteMessageID)")
            return
        }
        call.addRemoteCandidates(newCandidates)
    }
    
}

// MARK: - Group Call Handlers
extension CallService {
    
    private func handlePublish(signal: IncomingCallSignal) {
        client.logs.call.info(category: "CallService", message: "Got publish from: \(signal.userID), conversation: \(signal.conversationID)")
        membersManager.addMember(with: signal.userID, toConversationWith: signal.conversationID)
        guard let call = groupCall(with: signal.conversationID) else {
            return
        }
        call.subscribe(to: .user(signal.userID))
    }
    
    private func handleInvitation(signal: IncomingCallSignal) async {
        if let call = groupCall(with: signal.conversationID) {
            if call.state == .incoming {
                call.appendInviter(with: signal.userID)
            }
            return
        }
        guard let conversation = try? await client.conversations.fetchItem(id: signal.conversationID) else {
            client.logs.call.error(category: "CallService", message: "No conversation: \(signal.conversationID)")
            return
        }
        let inviters: [UserItem]
        if let user = try? await client.users.fetchItem(id: signal.userID) {
            inviters = [user]
        } else {
            inviters = []
        }
        // The push may have arrived during the fetches above. Don't suspend between this and storing the call.
        guard await !isCallEndedByPendingPush(signal: signal), !isInvalidated else {
            return
        }
        if let call = groupCall(with: signal.conversationID) {
            if call.state == .incoming {
                call.appendInviter(with: signal.userID)
            }
            return
        }
        client.logs.call.info(category: "CallService", message: "New group call from WebSocket")
        let uuid = UUID()
        let call = GroupCall(
            uuid: uuid,
            client: client,
            membersManager: membersManager,
            conversation: conversation,
            currentUser: currentUserItem,
            isOutgoing: false,
            inviters: inviters,
            invitees: [],
        )
        try? AudioSession.shared.activate(client: self)
        groupCallUUIDs[signal.conversationID] = uuid
        calls[uuid] = call
        if let token = callHost.acquireKeepAlive(.activeCall(uuid)) {
            activeCallTokens[uuid] = token
        }
        await client.beginCallMessaging(id: uuid)
        adapter.reportNewIncomingCall(call) { [weak self] error in
            guard let self else {
                return
            }
            if let error {
                let reason = Call.EndedReason(error: error)
                call.end(
                    reason: reason,
                    by: .local,
                    sendSignal: true,
                    recordHistory: true,
                    completion: nil,
                )
                self.client.logs.call.error(category: "CallService", message: "Incoming call is blocked by adapter: \(error)")
            } else {
                call.scheduleUnansweredTimer()
                let draft = LocalCallHistoryDraft(
                    messageID: UUID().uuidString.lowercased(),
                    conversationID: signal.conversationID,
                    userID: signal.userID,
                    category: .krakenInvite,
                    mediaDuration: nil,
                    status: .read,
                    quoteMessageID: nil,
                    createdAt: signal.createdAt,
                    isDisappearing: false,
                )
                Task { [client = self.client] in
                    _ = try? await client.recordCallHistoryMessage(draft)
                }
            }
        }
    }
    
    private func handleKrakenEnd(signal: IncomingCallSignal) {
        client.logs.call.info(category: "CallService", message: "KRAKEN_END from \(signal.userID)")
        membersManager.removeMember(with: signal.userID, fromConversationWith: signal.conversationID)
        guard let call = groupCall(with: signal.conversationID) else {
            return
        }
        call.reportEnd(fromUserWith: signal.userID)
    }
    
    private func handleKrakenCancel(signal: IncomingCallSignal) {
        client.logs.call.info(category: "CallService", message: "KRAKEN_CANCEL from \(signal.userID)")
        guard let call = groupCall(with: signal.conversationID) else {
            return
        }
        call.reportCancel(fromUserWith: signal.userID, createdAt: signal.createdAt)
    }
    
    private func handleKrakenDecline(signal: IncomingCallSignal) {
        client.logs.call.info(category: "CallService", message: "KRAKEN_DECLINE from \(signal.userID)")
        membersManager.removeMember(with: signal.userID, fromConversationWith: signal.conversationID)
        guard let call = groupCall(with: signal.conversationID) else {
            return
        }
        call.reportDecline(fromUserWith: signal.userID, createdAt: signal.createdAt)
    }
    
}

// MARK: - Private Works
extension CallService {
    
    private func call(with uuid: UUID) -> Call? {
        if let call = activeCall, call.uuid == uuid {
            call
        } else {
            calls[uuid]
        }
    }
    
    private func reloadCallAdapter() {
        guard !hasCall else {
            return
        }
        if callHost.isCallKitAvailable {
            if adapter == nil || !(adapter is CallKitAdapter) {
                client.logs.call.info(category: "CallService", message: "Using CallKitAdapter")
                adapter = callKitAdapter
                RTCAudioSession.sharedInstance().useManualAudio = true
            }
        } else {
            if adapter == nil || !(adapter is GeneralAdapter) {
                client.logs.call.info(category: "CallService", message: "Using GeneralAdapter")
                let general = generalAdapter ?? GeneralAdapter(service: self)
                generalAdapter = general
                adapter = general
                RTCAudioSession.sharedInstance().useManualAudio = false
            }
        }
    }
    
    private func releaseCallKeepAlive(uuid: UUID) {
        let token = activeCallTokens.removeValue(forKey: uuid)
        Task { [client] in
            await client.endCallMessaging(id: uuid)
            token?.release()
        }
    }
    
}
