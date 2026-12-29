import UIKit
import MixinFoundation
import MixinClient

final class HomeContainerViewController: UIViewController {
    
    static let viewDidAppearNotification = Notification.Name("one.mixin.messenger.HomeContainerViewController.ViewDidAppear")
    
    let homeTabBarController: HomeTabBarController
    var homeNavigationController: HomeNavigationController {
        homeTabBarController.selectedNavigationController
    }
    
    let clipSwitcher: ClipSwitcher
    let overlaysCoordinator = HomeOverlaysCoordinator()
    
    lazy var minimizedCallViewController: MinimizedCallViewController = {
        let controller: MinimizedCallViewController = makeAndAddOverlay()
        controller.callPresenter = session.callPresenter
        minimizedCallViewControllerIfLoaded = controller
        return controller
    }()
    
    lazy var minimizedClipSwitcherViewController: MinimizedClipSwitcherViewController = makeAndAddOverlay()
    lazy var minimizedPlaylistViewController: MinimizedPlaylistViewController = makeAndAddOverlay()
    
    override var childForStatusBarHidden: UIViewController? {
        topMostChild
    }
    
    override var childForStatusBarStyle: UIViewController? {
        topMostChild
    }
    
    override var childForHomeIndicatorAutoHidden: UIViewController? {
        topMostChild
    }
    
    public var topMostChild: UIViewController {
        if let switcher = clipSwitcher.fullscreenSwitcherIfLoaded, switcher.isShowing {
            return switcher
        } else {
            return homeTabBarController
        }
    }
    
    private(set) weak var minimizedCallViewControllerIfLoaded: MinimizedCallViewController?
    
    let session: SignedInSession
    private let sessionReporter: SessionReporter
    private var indexingTask: Task<Void, Never>?
    private var schemesTask: Task<Void, Never>?
    
    private var accountRefreshTask: Task<Void, Never>?
    private var contactsUploadTask: Task<Void, Never>?
    private var isCheckingAppsFlyerReferral = false
    
    init(session: SignedInSession, initialTab: HomeTabBarController.InitialTab) {
        self.session = session
        sessionReporter = SessionReporter(client: session.client)
        clipSwitcher = ClipSwitcher(session: session)
        homeTabBarController = HomeTabBarController(session: session, initialTab: initialTab)
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    deinit {
        indexingTask?.cancel()
        schemesTask?.cancel()
        accountRefreshTask?.cancel()
        contactsUploadTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        session.client.logs.general.info(category: "HomeContainer", message: "View did load with app state: \(UIApplication.shared.applicationStateString)")
        addChild(homeTabBarController)
        view.addSubview(homeTabBarController.view)
        homeTabBarController.view.snp.makeEdgesEqualToSuperview()
        homeTabBarController.didMove(toParent: self)
        
        // Messaging and missing attachment recovery start after the login checks.
        session.managedTasks.submit(RefreshAllTokensTask())
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive(_:)),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(presentAppsFlyerReferralCodeIfNeeded),
            name: AppsFlyerService.didResolveDeepLinkNotification,
            object: nil
        )
        sessionReporter.reportIfOutdated()
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else {
                return
            }
            NotificationManager.shared.registerForRemoteNotificationsIfAuthorized()
            Task { [calls = self.session.calls] in
                await calls.registerForPushKitNotificationsIfAvailable()
            }
        }
        session.callPresenter.attachCallInterfaceIfNeeded(to: self)
        if UIApplication.shared.applicationState != .background {
            initializeFTSIfNeeded()
            refreshExternalSchemesIfNeeded()
            session.managedTasks.submit(SyncOutputsTask())
            if PhoneContact.hasAccess, session.client.userDefaults.user[.autoUploadsContacts] {
                contactsUploadTask = Task(priority: .utility) { [weak self, client = session.client] in
                    defer {
                        self?.contactsUploadTask = nil
                    }
                    do {
                        try await Task.sleep(for: .seconds(2))
                        guard PhoneContact.hasAccess else {
                            return
                        }
                        let contacts = try await PhoneContact.fetchAll()
                        try await client.http.uploadContacts(contacts)
                    } catch {
                        if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                            client.logs.general.warning(category: "PhoneContacts", message: "Failed to upload contacts: \(error)")
                        }
                    }
                }
            }
        }
        if SpotlightManager.isAvailable {
            SpotlightManager.shared.indexIfNeeded(client: session.client)
        }
        clipSwitcher.loadClipsFromPreviousSession()
        session.walletConnect.reloadSessions()
        Task { [session] in
            do {
                let walletIDs = try await session.web3Store.wallets.walletIDs()
                for id in walletIDs {
                    session.managedTasks.submit(RefreshWeb3WalletTokenTask(walletID: id))
                    session.managedTasks.submit(SyncWeb3TransactionTask(walletID: id))
                }
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    session.client.logs.web3.warning(category: "HomeContainer", message: "Load wallet IDs: \(error)")
                }
            }
        }
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshAccountOrCheckTIPCounter()
        NotificationCenter.default.post(
            name: Self.viewDidAppearNotification,
            object: self
        )
        presentAppsFlyerReferralCodeIfNeeded()
        session.managedTasks.submit(RefreshDappsTask())
    }
    
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let overlays = overlaysCoordinator.visibleOverlays
        overlays.forEach { $0.alpha = 0 }
        coordinator.animate(alongsideTransition: nil) { (context) in
            overlays.forEach { $0.alpha = 1 }
        }
    }
    
    func showWalletViewController() {
        homeTabBarController.showWallet()
    }
    
    func share(context: ExternalSharingContext, webContext: MixinWebContext?) -> Bool {
        ExternalSharingConfirmationViewController.share(
            session: session,
            context: context,
            webContext: webContext,
        )
    }
    
    func presentReferralCode(_ code: String?) {
        let input = InputReferralCodeViewController(session: session, code: code, source: .manualSelection)
        present(input, animated: true)
    }
    
    func presentUserProfile(_ user: UserItem, refresh: Bool) {
        let profile = UserProfileViewController(session: session, user: user)
        profile.updateUserFromRemoteAfterReloaded = refresh
        present(profile, animated: true)
    }
    
    func presentGroupPreview(
        conversation: ConversationItem,
        codeID: String,
        participants: [GroupProfileViewController.IconParticipant],
        participantCount: Int,
    ) {
        let controller = GroupProfileViewController(
            session: session,
            conversation: conversation,
            codeID: codeID,
            previewParticipants: participants,
            participantCount: participantCount,
        )
        present(controller, animated: true)
    }
    
    func presentCustomerService(
        context: MixinWebContext,
        presentLoginLogsOnLongPressingTitle: Bool,
        reportingTags: [String: String]?,
    ) {
        let controller = CustomerServiceViewController(
            environment: .signedIn(session, context),
            presentLoginLogsOnLongPressingTitle: presentLoginLogsOnLongPressingTitle,
            reportingTags: reportingTags,
        )
        presentOnTopMostPresentedController(controller, animated: true)
    }
    
    func presentMyQRCode() {
        let client = session.client
        if let current = presentedViewController as? QRCodeViewController {
            if current.isShowingAccount {
                return
            } else {
                dismiss(animated: true)
            }
        }
        Task {
            let qrCode = QRCodeViewController(account: await client.account)
            present(qrCode, animated: true)
        }
    }
    
    @objc private func applicationDidBecomeActive(_ sender: Notification) {
        initializeFTSIfNeeded()
        refreshExternalSchemesIfNeeded()
    }
    
    @objc private func presentAppsFlyerReferralCodeIfNeeded() {
        guard isViewLoaded, view.window != nil else {
            return
        }
        guard presentedViewController == nil else {
            return
        }
        guard !isCheckingAppsFlyerReferral else {
            return
        }
        guard let code = AppsFlyerService.shared.pendingReferralCode() else {
            return
        }
        isCheckingAppsFlyerReferral = true
        Task { [weak self, session] in
            defer {
                self?.isCheckingAppsFlyerReferral = false
            }
            do {
                let referral = try await session.reward.referral()
                guard let self else {
                    return
                }
                if referral.hasBeenInvited {
                    AppsFlyerService.shared.clearPendingReferralCode()
                } else if view.window != nil, presentedViewController == nil {
                    let input = InputReferralCodeViewController(session: session, code: code, source: .deeplink)
                    present(input, animated: true)
                }
            } catch {
                session.client.logs.general.error(category: "HomeContainer", message: "Failed to load referral: \(error)")
            }
        }
    }
    
}

extension HomeContainerViewController {
    
    private func refreshAccountOrCheckTIPCounter() {
        guard accountRefreshTask == nil else {
            return
        }
        accountRefreshTask = Task { [weak self, weak session, tasks = session.managedTasks] in
            defer {
                self?.accountRefreshTask = nil
            }
            do {
                if await session?.tip.isCounterChecked == true {
                    try await session?.client.refreshAccount()
                    return
                }
                let interruption = try await tasks.run(CheckTIPCounterTask())
                try Task.checkCancellation()
                guard let interruption, let session else {
                    return
                }
                let intro = TIPIntroViewController(session: session, context: interruption)
                let navigation = TIPNavigationController(session: session, intro: intro)
                self?.presentOnTopMostPresentedController(navigation, animated: true)
            } catch {
                if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                    session?.client.logs.tip.warning(category: "Home", message: "Refresh account or check counter: \(error)")
                }
            }
        }
    }
    
    private func initializeFTSIfNeeded() {
        let client = session.client
        guard indexingTask == nil else {
            return
        }
        let limit: Int = switch DevicePerformance.current {
        case .low: 100
        case .medium: 500
        case .high: 1000
        }
        indexingTask = Task { [weak self] in
            defer {
                self?.indexingTask = nil
            }
            do {
                while !Task.isCancelled {
                    let finished = try await client.userStore { store in
                        try await store.indexMessageBatch(limit: limit)
                    }
                    if finished {
                        return
                    }
                    try await Task.sleep(for: .milliseconds(100))
                }
            } catch {
                if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.error(category: "Home", message: "Index messages: \(error)")
                }
            }
        }
    }
    
    private func refreshExternalSchemesIfNeeded() {
        let client = session.client
        guard schemesTask == nil, -client.userDefaults.crypto[.externalSchemesRefreshDate].timeIntervalSinceNow > .day else {
            return
        }
        schemesTask = Task { [weak self] in
            defer {
                self?.schemesTask = nil
            }
            do {
                let schemes = try await client.http.externalSchemes()
                try Task.checkCancellation()
                client.userDefaults.user[.externalSchemes] = schemes
                client.userDefaults.crypto[.externalSchemesRefreshDate] = Date()
            } catch {
                if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.warning(category: "Home", message: "Refresh external schemes: \(error)")
                }
            }
        }
    }
    
}

extension HomeContainerViewController {
    
    private func makeAndAddOverlay<Controller: HomeOverlayViewController>() -> Controller {
        let controller = Controller()
        controller.view.autoresizingMask = [.flexibleTopMargin, .flexibleLeftMargin]
        addChild(controller)
        view.addSubview(controller.view)
        controller.didMove(toParent: self)
        controller.updateViewSize()
        controller.panningController.placeViewNextToLastOverlayOrTopRight()
        overlaysCoordinator.register(overlay: controller.view)
        return controller
    }
    
}
