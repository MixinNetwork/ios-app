import UIKit
import MixinClient

@MainActor
final class CallPresenter {
    
    static let didActivateCallNotification = Notification.Name("one.mixin.messenger.CallService.DidActivateCall")
    static let didDeactivateCallNotification = Notification.Name("one.mixin.messenger.CallService.DidDeactivateCall")
    static let audioOutputDidChangeNotification = Notification.Name("one.mixin.messenger.CallService.AudioOutputDidChange")
    static let callUserInfoKey = "call"
    
    let service: CallService
    let client: MixinClient
    
    weak var screenLockManager: ScreenLockManager?
    
    private(set) var isInterfaceMinimized = false
    private(set) var audioOutput: CallAudioOutput = .builtInReceiver
    private(set) var activeCall: Call? {
        didSet {
            if let deactivatedCall = oldValue, deactivatedCall !== activeCall {
                NotificationCenter.default.post(
                    name: Self.didDeactivateCallNotification,
                    object: self,
                    userInfo: [Self.callUserInfoKey: deactivatedCall],
                )
            }
            if let call = activeCall, call !== oldValue {
                NotificationCenter.default.post(
                    name: Self.didActivateCallNotification,
                    object: self,
                    userInfo: [Self.callUserInfoKey: call],
                )
            }
        }
    }
    
    var hasCall: Bool {
        service.hasCall
    }
    
    var membersManager: GroupCallMembersManager {
        service.membersManager
    }
    
    private var viewController: CallViewController?
    private var observationTask: Task<Void, Never>?
    private var isInvalidated = false
    
    init(service: CallService) {
        self.service = service
        self.client = service.client
        self.observationTask = Task { @MainActor [weak self, service] in
            for await event in await service.uiEvents() {
                guard let self, !Task.isCancelled, !self.isInvalidated else {
                    return
                }
                self.handleUIEvent(event)
            }
        }
    }
    
    func invalidate() {
        guard !isInvalidated else {
            return
        }
        isInvalidated = true
        observationTask?.cancel()
        observationTask = nil
        activeCall = nil
        dismissCallingInterface()
    }
    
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
        let controller = GroupCallConfirmationViewController(conversation: conversation, presenter: self)
        controller.loadMembers(with: ids)
        addViewControllerAsContainersChildIfNeeded(controller)
        UIView.performWithoutAnimation(controller.view.layoutIfNeeded)
        controller.showContentViewIfNeeded(animated: true)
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
    
    func minimizeIfThereIsAnActiveCall() {
        guard activeCall != nil, !isInterfaceMinimized else {
            return
        }
        setInterfaceMinimized(true, animated: true, completion: nil)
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
        client.logs.call.info(category: "CallPresenter", message: "Interface minimized: \(minimized)")
    }
    
    func showCallingInterface(call: Call, animated: Bool) {
        if let confirmation = UIApplication.shared.homeContainerViewController?.children
            .compactMap({ $0 as? GroupCallConfirmationViewController })
            .first
        {
            removeViewControllerAsContainersChildIfNeeded(confirmation)
        }
        let viewController: CallViewController
        if let controller = self.viewController {
            viewController = controller
        } else {
            viewController = CallViewController(presenter: self)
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
            client.logs.call.info(category: "CallPresenter", message: "Minimized call view dismissed")
        }
        isInterfaceMinimized = false
    }
    
    func removeViewControllerAsContainersChildIfNeeded(_ viewController: CallViewController) {
        guard viewController.parent != nil else {
            return
        }
        viewController.willMove(toParent: nil)
        viewController.view.removeFromSuperview()
        viewController.removeFromParent()
    }
    
    func makePeerCall(with remoteUser: UserItem) {
        Task { [service] in
            await service.makePeerCall(with: remoteUser)
        }
    }
    
    func makeGroupCall(conversation: ConversationItem, invitees: [UserItem]) {
        Task { [service] in
            await service.makeGroupCall(conversation: conversation, invitees: invitees)
        }
    }
    
    func requestAnswerCall(with uuid: UUID) {
        Task { [service] in
            await service.requestAnswerCall(with: uuid)
        }
    }
    
    func requestSetMute(with uuid: UUID, muted: Bool, completion: @escaping Call.Completion) {
        Task { @MainActor [service] in
            do {
                try await service.requestSetMute(with: uuid, muted: muted)
                completion(nil)
            } catch {
                completion(error)
            }
        }
    }
    
    func requestEndCall(with uuid: UUID) {
        Task { [service] in
            await service.requestEndCall(with: uuid)
        }
    }
    
    func setAudioOutput(_ output: CallAudioOutput) {
        Task { [service] in
            await service.setAudioOutput(output)
        }
    }
    
    private func addViewControllerAsContainersChildIfNeeded(_ viewController: CallViewController) {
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
    
    private func handleUIEvent(_ event: CallUIEvent) {
        switch event {
        case let .activeCallChanged(call):
            activeCall = call
        case let .presentCallInterface(call, animated):
            showCallingInterface(call: call, animated: animated)
        case .dismissCallInterface:
            dismissCallingInterface()
        case let .audioOutputChanged(output):
            guard audioOutput != output else {
                return
            }
            audioOutput = output
            NotificationCenter.default.post(name: Self.audioOutputDidChangeNotification, object: self)
        case let .presentError(error):
            alert(error: error)
        case .microphoneDeniedOnIncomingCall:
            // CallHost sends a notification if the app is not active
            if UIApplication.shared.applicationState == .active {
                alert(error: CallError.microphonePermissionDenied)
            }
        }
    }
    
}
