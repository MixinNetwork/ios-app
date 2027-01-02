import UIKit
import MixinClient
import MixinFoundation

@MainActor
protocol CheckSessionEnvironmentChild { }

extension CheckSessionEnvironmentChild where Self: UIViewController {
    
    var sessionEnvironmentChecker: CheckSessionEnvironmentViewController? {
        parent as? CheckSessionEnvironmentViewController
        ?? navigationController?.parent as? CheckSessionEnvironmentViewController
    }
    
    var isCheckingSessionEnvironment: Bool {
        sessionEnvironmentChecker != nil
    }
    
    func checkSessionEnvironmentAgain() {
        sessionEnvironmentChecker?.check(pin: nil)
    }
    
}

final class CheckSessionEnvironmentViewController: LoginLoadingViewController {
    
    private(set) weak var contentViewController: UIViewController?
    
    private let session: SignedInSession
    private let sessionHost: AppSessionHost
    private let client: MixinClient
    private let logger: MixinLogger
    
    private lazy var restoreChatNavigationHandler = RestoreChatNavigationHandler()
    
    private weak var retryButton: UIButton?
    private weak var launchCoverView: UIView?
    
    private var pin: String?
    private var checkTask: Task<Void, Never>?
    private var checkingLeaseID: UUID?
    private var needsRefresh: Bool
    
    init(session: SignedInSession, sessionHost: AppSessionHost) {
        self.session = session
        self.sessionHost = sessionHost
        self.client = session.client
        self.logger = session.client.logs.login
        self.needsRefresh = session.client.userDefaults.global[.accountVerificationIntent] != nil
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        logger.debug(category: "CheckSessionEnv", message: "Deinit")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        let intent = client.userDefaults.global.accountVerificationIntent
        logger.info(
            category: "CheckSessionEnv",
            message: "View loaded with needsRefresh: \(needsRefresh), intent: \(intent?.debugDescription ?? "(null)")",
        )
        view.backgroundColor = R.color.background_secondary()
        
        let navigationBar = UINavigationBar()
        navigationBar.standardAppearance = .transparent
        navigationBar.scrollEdgeAppearance = .transparent
        topStackView.addArrangedSubview(navigationBar)
        let navigationItem = UINavigationItem()
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:))
        )
        navigationBar.setItems([navigationItem], animated: false)
        
        if !needsRefresh {
            let coverView = UIView()
            coverView.backgroundColor = view.backgroundColor
            coverView.accessibilityViewIsModal = true
            view.addSubview(coverView)
            coverView.snp.makeEdgesEqualToSuperview()
            launchCoverView = coverView
        }
        check(pin: nil)
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if view.window == nil {
            checkTask?.cancel()
        }
    }
    
    func check(pin: String?) {
        logger.info(category: "CheckSessionEnv", message: "Check environments")
        if let pin {
            self.pin = pin
        }
        checkTask?.cancel()
        reportBusy()
        checkingLeaseID = if case let .held(leaseID) = sessionHost.lockManager?.currentState {
            leaseID
        } else {
            nil
        }
        checkTask = Task {
            var operation = "Session verification"
            do {
                let defaults = client.userDefaults
                if defaults.global[.isClockSkewed] {
                    logger.info(category: "CheckSessionEnv", message: "Clock skewed")
                    reload(content: ClockSkewViewController(client: client))
                    return
                }
                let account: Account
                if needsRefresh {
                    logger.info(category: "CheckSessionEnv", message: "Reload account from remote then check")
                    operation = "Account refresh"
                    account = try await client.refreshAccount()
                    operation = "Session verification"
                    logger.info(
                        category: "CheckSessionEnv",
                        message: "Account refreshed, has_pin: \(account.hasPIN), has_safe: \(account.hasSafe)",
                    )
                    needsRefresh = false
                } else {
                    account = await client.account
                }
                try Task.checkCancellation()
                let intent = defaults.global.accountVerificationIntent
                if account.hasEmptyName {
                    logger.info(category: "CheckSessionEnv", message: "Create username")
                    let username = UsernameViewController(client: client)
                    reload(content: GeneralAppearanceNavigationController(rootViewController: username))
                    return
                }
                
                // Chat restoration saves to the databases. Create them before that.
                switch try await DatabaseUpgradeViewController.requirement(session: session) {
                case .upToDate:
                    break
                case .creation:
                    logger.info(category: "CheckSessionEnv", message: "Create db")
                    operation = "Database creation"
                    try await DatabaseUpgradeViewController.upgrade(session: session, sessionHost: sessionHost)
                    try Task.checkCancellation()
                    operation = "Session verification"
                case .migration:
                    logger.info(category: "CheckSessionEnv", message: "Upgrade db")
                    reload(content: DatabaseUpgradeViewController(session: session, sessionHost: sessionHost))
                    return
                }
                
                let signalReady = defaults.crypto[.isPrekeyLoaded]
                    && defaults.crypto[.isSessionSynchronized]
                    && defaults.user[.isCircleSynchronized]
                if defaults.account[.canRestoreFromPhone] {
                    logger.info(category: "CheckSessionEnv", message: "Restore chat")
                    let restore = RestoreChatViewController(session: session)
                    let navigationController = GeneralAppearanceNavigationController(rootViewController: restore)
                    navigationController.delegate = restoreChatNavigationHandler
                    reload(content: navigationController)
                    return
                } else if !signalReady {
                    logger.info(category: "CheckSessionEnv", message: "Load Signal")
                    let loading = SignalLoadingViewController(
                        session: session,
                        sessionHost: sessionHost,
                        intent: intent,
                    )
                    reload(content: GeneralAppearanceNavigationController(rootViewController: loading))
                    return
                } else if !account.hasPIN {
                    logger.info(category: "CheckSessionEnv", message: "Create PIN for account: \(account.userID)")
                    reload(content: TIPNavigationController(session: session, intent: .create))
                    return
                } else if !defaults.user[.loginPINValidated] {
                    operation = "PIN validation"
                    try await validatePIN(account: account)
                    return
                }
                
                let hasWallet = try await session.web3Store.wallets.hasClassicWallet()
                if !account.hasSafe || !hasWallet {
                    guard let pin = self.pin else {
                        logger.info(category: "CheckSessionEnv", message: "Missing PIN when registering necessaries")
                        operation = "PIN validation"
                        try await validatePIN(account: account)
                        return
                    }
                    needsRefresh = true
                    logger.info(category: "CheckSessionEnv", message: "Register necessaries for account: \(account.userID)")
                    operation = "Registration"
                    _ = try await session.tip.registerToSafeIfNeeded(account: account, pin: pin)
                    try await session.tip.registerDefaultCommonWalletIfNeeded(
                        pin: pin,
                        session: session,
                    )
                    try Task.checkCancellation()
                    logger.info(category: "CheckSessionEnv", message: "Necessaries registered")
                    needsRefresh = false
                }
                
                switch intent {
                case .signIn(.bip39Mnemonics), .signUp(.bip39Mnemonics):
                    break
                default:
                    await finishChecking(intent: intent)
                    return
                }
                let updated = await client.account
                if updated.hasSaltExported {
                    importBIP39Wallets()
                    return
                }
                guard let pin = self.pin else {
                    logger.error(category: "CheckSessionEnv", message: "Export mnemonics with no PIN")
                    operation = "PIN validation"
                    try await validatePIN(account: updated)
                    return
                }
                operation = "Mark mnemonics exported"
                try await { @concurrent [client, session, logger] in
                    let tip = session.tip
                    logger.info(category: "CheckSessionEnv", message: "Mark mnemonics exported")
                    let salt = try await tip.salt(pin: pin)
                    let master = try MasterKey.key(from: MixinMnemonics(entropy: salt))
                    let signature = try master.signature(for: Data(client.userID.utf8))
                    let publicKey = master.publicKey.rawRepresentation.hexEncodedString()
                    let response = try await tip.encrypt(
                        pin: pin,
                        body: .exportPrivate(userID: client.userID),
                    ) { [client] encryptedPIN, _ in
                        try await client.http.exportSalt(
                            encryptedPIN: encryptedPIN,
                            publicKey: publicKey,
                            signature: signature.hexEncodedString(),
                        )
                    }
                    try await client.updateAccount(response)
                    logger.info(category: "CheckSessionEnv", message: "Marking finished")
                }()
                try Task.checkCancellation()
                check(pin: nil)
            } catch {
                guard !Task.isCancelled else {
                    return
                }
                logger.error(category: "CheckSessionEnv", message: "\(operation) failed: \(error)")
                reportFailure(error)
            }
        }
    }
    
    /// Checks again once the access is resumed if the failure is caused by a lifecycle interruption,
    /// e.g. the app entered background. Otherwise shows the error with a retry button.
    func reportFailure(_ error: Error) {
        let isInterrupted = MixinClientError.isLifecycleInterruption(error)
            || error as? MixinClientError == .protectedDataUnavailable
        guard isInterrupted, let lockManager = sessionHost.lockManager else {
            showFailure(error)
            return
        }
        if let checkingLeaseID, lockManager.currentState == .held(leaseID: checkingLeaseID) {
            // The access was never lost. Checking again may fail with the same error forever.
            showFailure(error)
            return
        }
        logger.info(category: "CheckSessionEnv", message: "Interrupted, check again on resume")
        checkTask?.cancel()
        reportBusy()
        checkTask = Task { [weak self] in
            for await state in await lockManager.states() {
                guard let self, !Task.isCancelled else {
                    return
                }
                switch state {
                case .held:
                    check(pin: nil)
                    return
                case .failed(.requiresUpdate):
                    // The session host shows the update screen
                    return
                case let .failed(error):
                    showFailure(error)
                    return
                case .released, .acquiring, .draining, .releasing, .protectedDataUnavailable:
                    break
                }
            }
        }
    }
    
    private func showFailure(_ error: Error) {
        removeContentViewController()
        launchCoverView?.removeFromSuperview()
        activityIndicator.stopAnimating()
        descriptionLabel.text = error.localizedDescription
        descriptionLabel.textColor = R.color.error_red()
        var retryConfig: UIButton.Configuration = .filled()
        retryConfig.baseBackgroundColor = R.color.theme()
        retryConfig.baseForegroundColor = .white
        retryConfig.attributedTitle = AttributedString(
            string: R.string.localizable.retry(),
            scalingByFontSize: 16,
            weight: .medium
        )
        retryConfig.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 36, bottom: 11, trailing: 36)
        retryConfig.cornerStyle = .capsule
        let button = UIButton(configuration: retryConfig)
        button.addTarget(self, action: #selector(retry), for: .touchUpInside)
        bottomStackView.addArrangedSubview(button)
        self.retryButton = button
    }
    
    func finishCheckingForBIP39Session(welcomeWalletID: String?) {
        logger.info(category: "CheckSessionEnv", message: "BIP39 checking finished")
        if let id = welcomeWalletID {
            client.userDefaults.wallet[.lastSelectedWalletRawValue] = "c" + id
        }
        let intent = client.userDefaults.global.accountVerificationIntent
        Task {
            await finishChecking(intent: intent)
        }
    }
    
    @objc private func retry() {
        check(pin: nil)
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "check_session_env"]
        )
    }
    
    private func validatePIN(account: Account) async throws {
        logger.info(category: "CheckSessionEnv", message: "Validate PIN for account: \(account.userID)")
        let interruption = try await session.tip.checkCounter(with: account, timeoutInterval: 15)
        try Task.checkCancellation()
        if let interruption {
            logger.info(category: "CheckSessionEnv", message: "Interruption detected")
            let intro = TIPIntroViewController(session: session, context: interruption)
            reload(content: TIPNavigationController(session: session, intro: intro))
            switch interruption.action {
            case .create:
                break
            case .change:
                EventReporting.report(event: .loginPINVerify, tags: ["type": "pin_change"])
            case .migrate:
                EventReporting.report(event: .loginPINVerify, tags: ["type": "pin_upgrade"])
            }
        } else {
            logger.info(category: "CheckSessionEnv", message: "No interruption, start validation")
            let validation = LoginPINValidationViewController(session: session)
            reload(content: GeneralAppearanceNavigationController(rootViewController: validation))
        }
    }
    
    private func finishChecking(intent: AccountVerificationIntent?) async {
        guard !Task.isCancelled else {
            return
        }
        pin = nil
        client.userDefaults.account[.canRestoreFromPhone] = false
        client.userDefaults.global.accountVerificationIntent = nil
        client.finishLoginLogging()
        await client.startMessaging()
        await session.badges.load()
        launchCoverView?.removeFromSuperview()
        activityIndicator.stopAnimating()
        descriptionLabel.text = nil
        guard !Task.isCancelled else {
            return
        }
        // Replacing the root dismisses this controller. Let post-login contact sync finish.
        checkTask = nil
        let initialTab: HomeTabBarController.InitialTab = intent == nil ? .chat : .wallet
        view.window?.rootViewController = HomeContainerViewController(session: session, initialTab: initialTab)
        switch intent {
        case .signUp:
            logger.info(category: "CheckSessionEnv", message: "Sign up checking finished")
            EventReporting.report(event: .signUpEnd)
        case .signIn:
            logger.info(category: "CheckSessionEnv", message: "Sign in checking finished")
            EventReporting.report(event: .loginEnd)
            do {
                logger.info(category: "CheckSessionEnv", message: "Sync contacts")
                let contacts = try await client.http.friends()
                try await client.users.upsertProfiles(contacts)
            } catch {
                logger.warning(category: "CheckSessionEnv", message: "Failed to sync contacts: \(error)")
            }
        case nil:
            logger.info(category: "CheckSessionEnv", message: "App relaunch checking finished")
            return
        }
        if let phone = await client.account.phone, phone.hasPrefix(MixinKeys.testAccountPrefix) {
            return
        }
        logger.info(category: "CheckSessionEnv", message: "Initialize bots")
        let chinese = Locale.preferredLanguages.first?.hasPrefix("zh-Hans") == true
        let bots = [
            BotUserID.teamMixin,
            BotUserID.mixinRoute,
            BotUserID.marketAlerts,
            chinese ? BotUserID.mixinDiscourse : BotUserID.mixinCommunity,
            BotUserID.rewards,
            BotUserID.mixinCard,
            BotUserID.mixinCash,
            chinese ? BotUserID.mixinChineseGroup : BotUserID.mixinGlobalGroup,
        ]
        for id in bots {
            session.managedTasks.submit(AddBotIfNotFriendTask(userID: id))
        }
    }
    
}

// MARK: - BIP-39 Related
extension CheckSessionEnvironmentViewController {
    
    typealias BIP39MnemonicsGroup = (plain: BIP39Mnemonics, encrypted: EncryptedBIP39Mnemonics)
    
    func finishCheckingForBIP39Session(
        welcomeWalletID: String?,
        updateWalletSecretsWith mnemonics: BIP39MnemonicsGroup?,
    ) {
        logger.info(category: "CheckSessionEnv", message: "BIP39 checking finished")
        Task { [weak self, session, client, logger] in
            if let mnemonics {
                do {
                    let addresses = try await session.web3Store.addresses.addresses()
                    var walletIDs: Set<String> = []
                    for address in addresses {
                        guard let path = address.path, !walletIDs.contains(address.walletID) else {
                            continue
                        }
                        do {
                            let path = try DerivationPath(string: path)
                            let derivation: BIP39Mnemonics.Derivation
                            switch address.chainID {
                            case ChainID.bitcoin:
                                derivation = try mnemonics.plain.checkedDerivationForBitcoin(path: path)
                            case ChainID.pearl:
                                derivation = try mnemonics.plain.checkedDerivationForPearl(path: path)
                            case ChainID.ethereum:
                                derivation = try mnemonics.plain.checkedDerivationForEVM(path: path)
                            case ChainID.solana:
                                derivation = try mnemonics.plain.checkedDerivationForSolana(path: path)
                            default:
                                continue
                            }
                            if address.destination == derivation.address {
                                walletIDs.insert(address.walletID)
                            }
                        } catch {
                            continue
                        }
                    }
                    try await client.secrets { store in
                        for walletID in walletIDs {
                            logger.info(category: "CheckSessionEnv", message: "Saved mnemonics for wallet: \(walletID)")
                            try store.setImportedMnemonics(mnemonics.encrypted, forWalletID: walletID)
                        }
                    }
                } catch {
                    logger.error(category: "CheckSessionEnv", message: "Failed to save BIP-39 mnemonics: \(error)")
                }
            }
            self?.finishCheckingForBIP39Session(welcomeWalletID: welcomeWalletID)
        }
    }
    
    private func importBIP39Wallets() {
        guard let pin else {
            logger.error(category: "CheckSessionEnv", message: "Import BIP-39 Wallet with no PIN")
            check(pin: nil)
            return
        }
        logger.info(category: "CheckSessionEnv", message: "Import BIP-39 Wallet")
        reportBusy()
        Task { [weak self, session, client, logger] in
            do {
                let storedMnemonics = try await client.secrets { store in
                    try store.data(for: .mnemonics)
                }
                let entropy: Data
                if let storedMnemonics {
                    logger.info(category: "CheckSessionEnv", message: "Using mnemonics from KeyChain")
                    entropy = storedMnemonics
                } else {
                    logger.info(category: "CheckSessionEnv", message: "Using custodial salt as mnemonics")
                    // For 12/24 Mnemonics users with phone number added
                    // They have `.mnemonics` deleted by receiving account
                    // Use custodialSalt instead
                    entropy = try await session.tip.custodialSalt(pin: pin)
                }
                let mnemonics = try BIP39Mnemonics(entropy: entropy)
                let importWalletKey = try await session.tip.importedWalletEncryptionKey(pin: pin)
                let encryptedMnemonics = try EncryptedBIP39Mnemonics(
                    mnemonics: mnemonics,
                    key: importWalletKey,
                )
                guard let self else {
                    return
                }
                logger.info(category: "CheckSessionEnv", message: "Fetch addresses")
                let fetch = AddWalletFetchAddressViewController(
                    session: session,
                    mnemonics: mnemonics,
                    encryptedMnemonics: encryptedMnemonics,
                    behavior: .breaksOnImportedWalletFound({ [weak self] walletID in
                        self?.finishCheckingForBIP39Session(
                            welcomeWalletID: walletID,
                            updateWalletSecretsWith: (mnemonics, encryptedMnemonics),
                        )
                    }),
                )
                let navigation = GeneralAppearanceNavigationController(rootViewController: fetch)
                self.reload(content: navigation)
            } catch {
                logger.error(category: "CheckSessionEnv", message: "Import failed: \(error)")
                self?.reportFailure(error)
            }
        }
    }
    
}

// MARK: - UI Works
extension CheckSessionEnvironmentViewController {
    
    private func removeContentViewController() {
        if let content = contentViewController {
            content.willMove(toParent: nil)
            content.view.removeFromSuperview()
            content.removeFromParent()
        }
    }
    
    private func reload(content: UIViewController) {
        removeContentViewController()
        launchCoverView?.removeFromSuperview()
        addChild(content)
        view.addSubview(content.view)
        content.view.snp.makeEdgesEqualToSuperview()
        content.didMove(toParent: self)
        self.contentViewController = content
    }
    
    private func reportBusy() {
        removeContentViewController()
        retryButton?.removeFromSuperview()
        activityIndicator.startAnimating()
        descriptionLabel.text = R.string.localizable.initializing()
        descriptionLabel.textColor = R.color.text_tertiary()
    }
    
}

// MARK: - Navigation Classes
extension CheckSessionEnvironmentViewController {
    
    private final class RestoreChatNavigationHandler: NSObject, UINavigationControllerDelegate {
        
        func navigationController(
            _ navigationController: UINavigationController,
            animationControllerFor operation: UINavigationController.Operation,
            from fromVC: UIViewController,
            to toVC: UIViewController,
        ) -> UIViewControllerAnimatedTransitioning? {
            switch operation {
            case .push where toVC is PopupNavigationAnimating:
                PopInNavigationAnimator()
            case .pop where fromVC is PopupNavigationAnimating:
                PopOutNavigationAnimator()
            default:
                nil
            }
        }
        
    }
    
}
