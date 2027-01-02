import UIKit
import MixinClient
import MixinFoundation

final class SceneDelegate: UIResponder {
    
    private(set) var mainWindow: Window?
    private(set) var galleryWindow: GalleryWindow?
    private(set) var screenLockManager: ScreenLockManager?
    private(set) var screenLockWindow: Window?
    
    private var pendingShortcutItem: UIApplicationShortcutItem?
    private var pendingURL: (url: URL, source: URLRouter.Source)?
    private var pendingUserActivity: NSUserActivity?
    private var pendingConversationID: String?
    private var openConversationTask: Task<Void, Never>?
    
    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePendingEventsIfNeeded),
            name: HomeContainerViewController.viewDidAppearNotification,
            object: nil,
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePendingEventsIfNeeded),
            name: ScreenLockManager.didUnlockNotification,
            object: nil,
        )
    }
    
    deinit {
        openConversationTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
    
}

extension SceneDelegate: UISceneDelegate {
    
    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions,
    ) {
        guard let windowScene = scene as? UIWindowScene else {
            return
        }
        
        let mainWindow = Window(windowScene: windowScene)
        mainWindow.windowLevel = .normal
        mainWindow.backgroundColor = .black
        mainWindow.rootViewController = ProtectedDataUnavailableViewController()
        mainWindow.isHidden = false
        self.mainWindow = mainWindow
        updateKeyWindow()
        
        let sessionHost = AppDelegate.current.sessionHost
        sessionHost.delegate = self
        applySessionState(sessionHost.sessionState, sessionHost: sessionHost)
        
        if let shortcutItem = connectionOptions.shortcutItem {
            handleShortcutItem(shortcutItem)
        }
        if let urlContext = connectionOptions.urlContexts.first {
            handleURL(urlContext.url, from: .openURL)
        }
        if let userActivity = connectionOptions.userActivities.first {
            handleUserActivity(userActivity)
        }
    }
    
    func sceneDidDisconnect(_ scene: UIScene) {
        
    }
    
    func sceneDidBecomeActive(_ scene: UIScene) {
        handlePendingEventsIfNeeded()
    }
    
    func sceneWillResignActive(_ scene: UIScene) {
        
    }
    
    func sceneWillEnterForeground(_ scene: UIScene) {
        if let windowScene = scene as? UIWindowScene,
           windowScene.interfaceOrientation.isLandscape,
           let pipController = galleryWindow?.galleryViewController.pipController,
           pipController.isPictureInPictureActive
        {
            if #available(iOS 16.0, *) {
                windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            } else {
                let portrait = Int(UIInterfaceOrientation.portrait.rawValue)
                UIDevice.current.setValue(portrait, forKey: "orientation")
            }
        }
    }
    
    func sceneDidEnterBackground(_ scene: UIScene) {
        // ProcessLockManager observes UIApplication.didEnterBackgroundNotification
        // to drain pending outgoing work, close storage, and release the process lock.
    }
    
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url else {
            return
        }
        handleURL(url, from: .openURL)
    }
    
    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        handleUserActivity(userActivity)
    }
    
}

extension SceneDelegate: UIWindowSceneDelegate {
    
    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void,
    ) {
        let handled = handleShortcutItem(shortcutItem)
        completionHandler(handled)
    }
    
    func windowScene(
        _ windowScene: UIWindowScene,
        supportedInterfaceOrientationsFor window: UIWindow?,
    ) -> UIInterfaceOrientationMask {
        let window = window ?? windowScene.keyWindow
        if let gallery = window?.rootViewController as? GalleryViewController,
           gallery.currentItemViewController is GalleryVideoItemViewController
        {
            return .all
        } else {
            return .portrait
        }
    }
    
}

extension SceneDelegate: AppSessionHost.Delegate {
    
    func sessionHost(_ host: AppSessionHost, didChangeState state: AppSessionHost.SessionState) {
        applySessionState(state, sessionHost: host)
    }
    
    func sessionHost(_ host: AppSessionHost, didResumeAccess client: MixinClient) {
        handlePendingEventsIfNeeded()
    }
    
    func sessionHost(_ host: AppSessionHost, didDetectClockSkew client: MixinClient) {
        guard let mainWindow else {
            return
        }
        tearDownGalleryWindow()
        if let controller = mainWindow.rootViewController as? CheckSessionEnvironmentViewController,
           controller.contentViewController is ClockSkewViewController
        {
            // Do nothing, the view controller can handle the error by itself.
        } else {
            guard let session = host.signedInSession, session.client === client else {
                return
            }
            mainWindow.rootViewController = CheckSessionEnvironmentViewController(
                session: session,
                sessionHost: host,
            )
        }
    }
    
    private func applySessionState(
        _ state: AppSessionHost.SessionState,
        sessionHost: AppSessionHost,
    ) {
        let loginLogger = sessionHost.logs.login
        guard let mainWindow else {
            return
        }
        let session: SignedInSession?
        let client: MixinClient?
        switch state {
        case .signedIn(let signedInSession):
            session = signedInSession
            client = signedInSession.client
        case .launching, .protectedDataUnavailable, .requiresUpdate, .onboarding, .failed:
            session = nil
            client = nil
        }
        if screenLockManager?.client !== client {
            screenLockManager?.invalidate()
            screenLockManager = session.map {
                ScreenLockManager(client: $0.client, callPresenter: $0.callPresenter, sceneDelegate: self)
            }
            session?.callPresenter.screenLockManager = screenLockManager
        }
        mainWindow.updateUserInterfaceStyle(client: client)
        switch state {
        case .launching, .protectedDataUnavailable, .failed:
            if !(mainWindow.rootViewController is ProtectedDataUnavailableViewController) {
                tearDownGalleryWindow()
                mainWindow.rootViewController = ProtectedDataUnavailableViewController()
                mainWindow.isHidden = false
                updateKeyWindow()
            }
            UIApplication.shared.setShortcutItemsEnabled(false)
        case .requiresUpdate:
            pendingShortcutItem = nil
            pendingURL = nil
            pendingUserActivity = nil
            pendingConversationID = nil
            openConversationTask?.cancel()
            tearDownGalleryWindow()
            mainWindow.endEditing(true)
            mainWindow.rootViewController = GeneralAppearanceNavigationController(
                rootViewController: UpdateViewController(logger: loginLogger),
            )
            UIApplication.shared.setShortcutItemsEnabled(false)
            mainWindow.isHidden = false
            updateKeyWindow()
        case let .onboarding(client):
            pendingShortcutItem = nil
            pendingURL = nil
            pendingUserActivity = nil
            pendingConversationID = nil
            openConversationTask?.cancel()
            tearDownGalleryWindow()
            mainWindow.endEditing(true)
            mainWindow.rootViewController = LoginNavigationController(client: client)
            UIApplication.shared.setShortcutItemsEnabled(false)
            mainWindow.isHidden = false
            updateKeyWindow()
        case let .signedIn(session):
            let isSigningIn = mainWindow.rootViewController is LoginNavigationController
            tearDownGalleryWindow()
            mainWindow.rootViewController = CheckSessionEnvironmentViewController(
                session: session,
                sessionHost: sessionHost,
            )
            UIApplication.shared.setShortcutItemsEnabled(true)
            mainWindow.isHidden = false
            updateKeyWindow()
            if !isSigningIn {
                screenLockManager?.lockScreenIfNeeded()
            }
        }
    }
    
}

extension SceneDelegate {
    
    func prepareGalleryWindow(session: SignedInSession) -> GalleryWindow? {
        if let galleryWindow, galleryWindow.galleryViewController.session === session {
            return galleryWindow
        } else if let scene = mainWindow?.windowScene {
            tearDownGalleryWindow()
            let window = GalleryWindow(windowScene: scene, session: session)
            window.windowLevel = .normal + 1
            self.galleryWindow = window
            return window
        } else {
            return nil
        }
    }
    
    func showGalleryWindow() {
        guard let galleryWindow else {
            return
        }
        galleryWindow.isHidden = false
        updateKeyWindow()
        galleryWindow.layoutIfNeeded()
        // Commit the prepared gallery content before starting its transition animation.
        CATransaction.flush()
    }
    
    func hideGalleryWindow() {
        guard let galleryWindow else {
            return
        }
        galleryWindow.isHidden = true
        updateKeyWindow()
    }
    
    func dismissModalPresentations(completion: @escaping () -> Void) {
        let dismissModals = { [weak self] in
            guard let root = self?.mainWindow?.rootViewController else {
                completion()
                return
            }
            var controller: UIViewController? = root
            while let current = controller {
                if let coordinator = current.transitionCoordinator {
                    let waitsForTransition = coordinator.animate(alongsideTransition: nil) { _ in
                        DispatchQueue.main.async {
                            self?.dismissModalPresentations(completion: completion)
                        }
                    }
                    if waitsForTransition {
                        return
                    }
                }
                if current.isBeingPresented || current.isBeingDismissed {
                    DispatchQueue.main.async {
                        self?.dismissModalPresentations(completion: completion)
                    }
                    return
                }
                controller = current.presentedViewController
            }
            if root.presentedViewController != nil {
                root.dismiss(animated: true, completion: completion)
            } else {
                completion()
            }
        }
        if let gallery = galleryWindow?.galleryViewController, gallery.isPresented {
            gallery.dismiss(transitionViewInitialOffsetY: 0, completion: dismissModals)
        } else {
            dismissModals()
        }
    }
    
    func showScreenLockWindow(rootViewController: ScreenLockViewController) {
        guard screenLockWindow == nil, let windowScene = mainWindow?.windowScene else {
            return
        }
        windowScene.keyWindow?.endEditing(true)
        let screenLockWindow = Window(windowScene: windowScene)
        screenLockWindow.updateUserInterfaceStyle(client: screenLockManager?.client)
        screenLockWindow.windowLevel = .normal + 2
        screenLockWindow.rootViewController = rootViewController
        self.screenLockWindow = screenLockWindow
        screenLockWindow.isHidden = false
        updateKeyWindow()
    }
    
    func hideScreenLockWindow() {
        screenLockWindow?.isHidden = true
        screenLockWindow?.rootViewController = nil
        screenLockWindow = nil
        updateKeyWindow()
    }
    
    private func updateKeyWindow() {
        // A transition or logout must never take focus away from the lock screen.
        if let screenLockWindow, !screenLockWindow.isHidden {
            screenLockWindow.makeKey()
        } else if let galleryWindow, !galleryWindow.isHidden {
            galleryWindow.makeKey()
        } else {
            mainWindow?.makeKey()
        }
    }
    
    private func tearDownGalleryWindow() {
        guard let galleryWindow else {
            return
        }
        galleryWindow.galleryViewController.tearDown()
        galleryWindow.isHidden = true
        galleryWindow.rootViewController = nil
        self.galleryWindow = nil
        updateKeyWindow()
    }
    
}

extension SceneDelegate {
    
    /// Opens the conversation once home is on screen, the screen is unlocked, and the database is accessible.
    func openConversation(id: String) {
        guard canAcceptIncomingEvents else {
            return
        }
        pendingConversationID = id
        openPendingConversationIfNeeded()
    }
    
    private var canAcceptIncomingEvents: Bool {
        switch AppDelegate.current.sessionHost.sessionState {
        case .launching, .protectedDataUnavailable, .signedIn:
            true
        case .onboarding, .requiresUpdate, .failed:
            false
        }
    }
    
    private var eventSession: SignedInSession? {
        guard screenLockManager?.isLocked != true,
              let session = AppDelegate.current.sessionHost.signedInSession,
              UIApplication.shared.homeContainerViewController?.session === session else {
            return nil
        }
        return session
    }
    
    @discardableResult
    private func handleShortcutItem(_ shortcutItem: UIApplicationShortcutItem) -> Bool {
        guard canAcceptIncomingEvents else {
            return false
        }
        guard eventSession != nil else {
            pendingShortcutItem = shortcutItem
            return true
        }
        pendingShortcutItem = nil
        return performShortcutItem(shortcutItem)
    }
    
    @discardableResult
    private func handleURL(_ url: URL, from source: URLRouter.Source) -> Bool {
        if AppsFlyerService.shared.handleURL(url) {
            return true
        }
        guard canAcceptIncomingEvents else {
            return false
        }
        guard let session = eventSession else {
            pendingURL = (url, source)
            return true
        }
        pendingURL = nil
        return session.urlRouter.open(url, from: source)
    }
    
    @discardableResult
    private func handleUserActivity(_ userActivity: NSUserActivity) -> Bool {
        if let handled = AppsFlyerService.shared.handleUserActivity(userActivity) {
            return handled
        }
        guard canAcceptIncomingEvents else {
            return false
        }
        guard let session = eventSession else {
            pendingUserActivity = userActivity
            return true
        }
        pendingUserActivity = nil
        return performUserActivity(userActivity, session: session)
    }
    
    @objc private func handlePendingEventsIfNeeded() {
        guard let session = eventSession else {
            return
        }
        if let shortcutItem = pendingShortcutItem {
            pendingShortcutItem = nil
            performShortcutItem(shortcutItem)
        }
        if let (url, source) = pendingURL {
            pendingURL = nil
            _ = session.urlRouter.open(url, from: source)
        }
        if let userActivity = pendingUserActivity {
            pendingUserActivity = nil
            performUserActivity(userActivity, session: session)
        }
        openPendingConversationIfNeeded()
    }
    
    private func openPendingConversationIfNeeded() {
        guard let conversationID = pendingConversationID, let session = eventSession else {
            return
        }
        // Restart instead of skipping when a task is in flight. That one may be about to fail
        // with an interruption, and the event that triggered this call may be the last chance to retry.
        openConversationTask?.cancel()
        openConversationTask = Task { @MainActor [weak self] in
            let conversation: ConversationItem?
            do {
                conversation = try await session.client.conversations.fetchItem(id: conversationID)
            } catch {
                guard let self, !Task.isCancelled else {
                    return
                }
                let isRetryable = MixinClientError.isLifecycleInterruption(error)
                    || error as? MixinClientError == .protectedDataUnavailable
                if !isRetryable {
                    self.pendingConversationID = nil
                }
                // A retryable one stays pending until `sessionHost(_:didResumeAccess:)`
                session.client.logs.general.warning(
                    category: "SceneDelegate",
                    message: "Failed to open conversation: \(error), will retry: \(isRetryable)",
                )
                return
            }
            // Leave it pending if the screen is locked or the session is replaced during the fetch
            guard let self, !Task.isCancelled, self.eventSession === session else {
                return
            }
            self.pendingConversationID = nil
            guard let conversation, conversation.status == ConversationStatus.success.rawValue else {
                return
            }
            self.dismissModalPresentations {
                let push = {
                    let controller = ConversationViewController.instance(session: session, conversation: conversation)
                    UIApplication.shared.homeNavigationController?.pushViewController(afterRoot: controller)
                }
                let home = UIApplication.shared.homeContainerViewController
                home?.clipSwitcher.hideFullscreenSwitcher()
                var webControllers = home?.children.compactMap { $0 as? MixinWebViewController } ?? []
                if let last = webControllers.popLast() {
                    for webController in webControllers {
                        webController.minimizeWithAnimation()
                    }
                    last.minimizeWithAnimation(completion: push)
                } else {
                    push()
                }
            }
            session.callPresenter.minimizeIfThereIsAnActiveCall()
        }
    }
    
    @discardableResult
    private func performShortcutItem(_ shortcutItem: UIApplicationShortcutItem) -> Bool {
        guard let itemType = UIApplicationShortcutItem.ItemType(rawValue: shortcutItem.type) else {
            return false
        }
        switch itemType {
        case .scanQrCode:
            UIApplication.shared.homeNavigationController?.pushQRCodeScannerViewController()
        case .wallet:
            UIApplication.shared.homeContainerViewController?.showWalletViewController()
        case .myQrCode:
            UIApplication.shared.homeContainerViewController?.presentMyQRCode()
        }
        return true
    }
    
    @discardableResult
    private func performUserActivity(_ userActivity: NSUserActivity, session: SignedInSession) -> Bool {
        if SpotlightManager.isAvailable && SpotlightManager.shared.canContinue(activity: userActivity) {
            SpotlightManager.shared.contiune(activity: userActivity)
            return true
        } else if userActivity.activityType == NSUserActivityTypeBrowsingWeb, let url = userActivity.webpageURL {
            return session.urlRouter.open(url, from: .userActivity)
        }
        return false
    }
    
}
