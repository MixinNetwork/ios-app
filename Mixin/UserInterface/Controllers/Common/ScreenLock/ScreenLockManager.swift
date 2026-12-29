import UIKit
import SnapKit
import LocalAuthentication
import MixinClient

@MainActor
final class ScreenLockManager {
    
    static let didUnlockNotification = Notification.Name("one.mixin.messenger.ScreenLockManager.DidUnlock")
    
    private enum State: String {
        case none
        case authenticationFailed
        case authenticationSucceed
        case didEnterBackground
        case willResignActive
        case didBecomeActive
    }
    
    var hasOtherBiometricAuthInProgress = false
    var screenLockViewDidHide: (() -> Void)?
    
    private(set) var isLocked = false
    private(set) var isLastAuthenticationStillValid = false
    
    private var context: LAContext?
    private var viewController: ScreenLockViewController?
    private var hasLastBiometricAuthenticationFailed = false
    private var state: State = .none {
        didSet {
            guard isBiometricAuthenticationEnabled else {
                return
            }
            updateState(from: oldValue, to: state)
        }
    }
    
    let client: MixinClient
    private let callPresenter: CallPresenter
    private weak var sceneDelegate: SceneDelegate?
    
    init(client: MixinClient, callPresenter: CallPresenter, sceneDelegate: SceneDelegate) {
        self.client = client
        self.callPresenter = callPresenter
        self.sceneDelegate = sceneDelegate
        NotificationCenter.default.addObserver(self, selector: #selector(applicationWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }
    
}

extension ScreenLockManager {
    
    func invalidate() {
        NotificationCenter.default.removeObserver(self)
        context?.invalidate()
        context = nil
        screenLockViewDidHide = nil
        if isLocked {
            sceneDelegate?.hideScreenLockWindow()
            isLocked = false
        }
        viewController = nil
    }
    
    func lockScreenIfNeeded() {
        guard needsBiometricAuthentication else {
            return
        }
        showScreenLockView()
        performBiometricAuthentication()
    }
    
    func showUnlockScreenView() {
        showScreenLockView()
        viewController?.showUnlockOption(true)
    }
    
    var needsBiometricAuthentication: Bool {
        guard isBiometricAuthenticationEnabled else {
            return false
        }
        let settings = client.userDefaults.user
        if let date = settings[.lastLockScreenBiometricVerifiedDate] {
            return -date.timeIntervalSinceNow > settings[.lockScreenTimeoutInterval]
        } else {
            return true
        }
    }
    
    func performBiometricAuthentication(completion: ((Bool) -> Void)? = nil) {
        context?.invalidate()
        let context = LAContext()
        self.context = context
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            self.state = .authenticationFailed
            return
        }
        let reason = R.string.localizable.screen_lock_unlock(BiometryType.lockScreen.localizedName)
        let contextID = ObjectIdentifier(context)
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, _ in
            DispatchQueue.main.async {
                guard let self, self.context.map(ObjectIdentifier.init) == contextID else {
                    completion?(false)
                    return
                }
                self.state = success ? .authenticationSucceed : .authenticationFailed
                completion?(success)
            }
        }
    }
    
    private var isBiometricAuthenticationEnabled: Bool {
        BiometryType.lockScreen != .none && client.userDefaults.user[.lockScreenWithBiometricAuthentication] == true
    }
    
    private func showScreenLockView() {
        guard !isLocked,
              let sceneDelegate,
              sceneDelegate.mainWindow != nil
        else {
            return
        }
        isLocked = true
        let viewController = ScreenLockViewController()
        self.viewController = viewController
        viewController.tapUnlockAction = { [weak self] in
            self?.performBiometricAuthentication()
        }
        sceneDelegate.showScreenLockWindow(rootViewController: viewController)
    }
    
    private func hideScreenLockView() {
        let wasLocked = isLocked
        viewController = nil
        sceneDelegate?.hideScreenLockWindow()
        isLocked = false
        if wasLocked {
            NotificationCenter.default.post(name: Self.didUnlockNotification, object: self)
            screenLockViewDidHide?()
            screenLockViewDidHide = nil
        }
    }
    
}

extension ScreenLockManager {
    
    @objc private func applicationWillResignActive() {
        guard !hasOtherBiometricAuthInProgress else {
            return
        }
        state = .willResignActive
    }
    
    @objc private func applicationDidBecomeActive() {
        state = .didBecomeActive
    }
    
    @objc private func applicationDidEnterBackground() {
        state = .didEnterBackground
    }
    
}

extension ScreenLockManager {
    
    private func updateState(from: State, to: State) {
        switch to {
        case .willResignActive:
            if from == .didBecomeActive && callPresenter.hasCall && !callPresenter.isInterfaceMinimized {
                return
            }
            if isBiometricAuthenticationEnabled {
                showScreenLockView()
                if !hasLastBiometricAuthenticationFailed {
                    viewController?.showUnlockOption(false)
                }
            }
        case .didBecomeActive:
            if from == .didEnterBackground {
                if needsBiometricAuthentication {
                    if callPresenter.hasCall {
                        if callPresenter.isInterfaceMinimized {
                            showScreenLockView()
                            performBiometricAuthentication()
                        } else {
                            hideScreenLockView()
                        }
                    } else {
                        showScreenLockView()
                        performBiometricAuthentication()
                    }
                } else {
                    hideScreenLockView()
                }
            } else if from == .willResignActive {
                if !hasLastBiometricAuthenticationFailed {
                    hideScreenLockView()
                }
            }
        case .didEnterBackground:
            if !hasLastBiometricAuthenticationFailed {
                client.userDefaults.user[.lastLockScreenBiometricVerifiedDate] = Date()
            }
            isLastAuthenticationStillValid = false
            viewController?.showUnlockOption(false)
        case .authenticationSucceed:
            isLastAuthenticationStillValid = true
            hasLastBiometricAuthenticationFailed = false
            hideScreenLockView()
            client.userDefaults.user[.lastLockScreenBiometricVerifiedDate] = Date()
        case .authenticationFailed:
            hasLastBiometricAuthenticationFailed = true
            viewController?.showUnlockOption(true)
        default:
            break
        }
    }
    
}
