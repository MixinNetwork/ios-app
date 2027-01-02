import UIKit
import MixinClient

final class HomeTabBarController: UITabBarController {
    
    enum InitialTab {
        case chat
        case wallet
    }
    
    private enum WalletChainCheck {
        case pending
        case checking
        case requiresUnlock(UnlockableCommonWalletChain)
        case ready
    }
    
    private let session: SignedInSession
    private let chatNavigationController: HomeNavigationController
    
    private let walletNavigationController: HomeNavigationController
    private let walletContainerViewController: WalletContainerViewController
    private let marketNavigationController: HomeNavigationController
    private let marketDashboardViewController: MarketDashboardViewController
    private let exploreMoreNavigationController: HomeNavigationController
    private let exploreMoreViewController: ExploreMoreViewController
    
    private var pendingInitialWalletValidation: Bool
    private var walletChainCheck: WalletChainCheck = .pending
    
    var selectedNavigationController: HomeNavigationController {
        loadViewIfNeeded()
        return selectedViewController as? HomeNavigationController ?? chatNavigationController
    }
    
    override var childForStatusBarHidden: UIViewController? {
        selectedViewController
    }
    
    override var childForStatusBarStyle: UIViewController? {
        selectedViewController
    }
    
    override var childForHomeIndicatorAutoHidden: UIViewController? {
        selectedViewController
    }
    
    init(session: SignedInSession, initialTab: InitialTab) {
        self.session = session
        let storyboard = UIStoryboard(name: "Home", bundle: nil)
        let homeViewController = storyboard.instantiateViewController(identifier: "home") { coder in
            HomeViewController(session: session, coder: coder)
        }
        let walletContainerViewController = WalletContainerViewController(session: session)
        let marketDashboardViewController = MarketDashboardViewController(session: session)
        let exploreMoreViewController = ExploreMoreViewController(session: session)
        self.chatNavigationController = HomeNavigationController(
            session: session,
            rootViewController: homeViewController,
        )
        
        self.walletContainerViewController = walletContainerViewController
        self.walletNavigationController = HomeNavigationController(
            session: session,
            rootViewController: walletContainerViewController,
        )
        
        self.marketDashboardViewController = marketDashboardViewController
        self.marketNavigationController = HomeNavigationController(
            session: session,
            rootViewController: marketDashboardViewController,
        )
        
        self.exploreMoreViewController = exploreMoreViewController
        self.exploreMoreNavigationController = HomeNavigationController(
            session: session,
            rootViewController: exploreMoreViewController,
        )
        
        pendingInitialWalletValidation = initialTab == .wallet
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        delegate = self
        let tintColor = R.color.icon_tint()
        tabBar.tintColor = tintColor
        tabBar.unselectedItemTintColor = tintColor
        let appearance = tabBar.standardAppearance
        for itemAppearance in [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance,
        ] {
            itemAppearance.normal.iconColor = tintColor
            itemAppearance.selected.iconColor = tintColor
            itemAppearance.normal.titleTextAttributes[.foregroundColor] = tintColor
            itemAppearance.selected.titleTextAttributes[.foregroundColor] = tintColor
            itemAppearance.normal.badgeBackgroundColor = .clear
            itemAppearance.normal.badgeTextAttributes = [
                .font: UIFont.systemFont(ofSize: 10),
                .foregroundColor: R.color.error_red()!,
            ]
            itemAppearance.selected.badgeBackgroundColor = .clear
            itemAppearance.selected.badgeTextAttributes = [
                .font: UIFont.systemFont(ofSize: 10),
                .foregroundColor: R.color.error_red()!,
            ]
        }
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
        
        chatNavigationController.tabBarItem = UITabBarItem(
            title: R.string.localizable.chats(),
            image: R.image.home_tab_chat(),
            selectedImage: R.image.home_tab_chat_selected(),
        )
        walletNavigationController.tabBarItem = UITabBarItem(
            title: R.string.localizable.wallets(),
            image: R.image.home_tab_wallet(),
            selectedImage: R.image.home_tab_wallet_selected(),
        )
        marketNavigationController.tabBarItem = UITabBarItem(
            title: R.string.localizable.markets(),
            image: R.image.home_tab_market(),
            selectedImage: R.image.home_tab_market_selected(),
        )
        exploreMoreNavigationController.tabBarItem = UITabBarItem(
            title: R.string.localizable.more(),
            image: R.image.home_tab_more(),
            selectedImage: R.image.home_tab_more_selected(),
        )
        viewControllers = [
            chatNavigationController,
            walletNavigationController,
            marketNavigationController,
            exploreMoreNavigationController,
        ]
        customizableViewControllers = nil
        exploreMoreNavigationController.tabBarItem.badgeValue = session.badges.hasViewed(.moreTab) ? nil : "●"
        if pendingInitialWalletValidation {
            selectedViewController = walletNavigationController
        }
        handleTabSelection()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if pendingInitialWalletValidation {
            showWallet()
        }
    }
    
    func showWallet() {
        loadViewIfNeeded()
        pendingInitialWalletValidation = false
        if shouldSelectWallet() {
            selectWallet()
        }
    }
    
    func searchMarket(keyword: String, animated: Bool) {
        selectedViewController = marketNavigationController
        handleTabSelection()
        let controller = SearchMarketViewController(session: session)
        controller.search(keyword: keyword)
        marketNavigationController.pushViewController(controller, animated: animated)
    }
    
    private func shouldSelectWallet() -> Bool {
        guard walletNavigationController.tabBarItem.isEnabled, presentedViewController == nil else {
            return false
        }
        switch walletChainCheck {
        case .pending:
            walletChainCheck = .checking
            Task { [weak self, session] in
                do {
                    var result = WalletChainCheck.ready
                    for (id, chain) in [(ChainID.bitcoin, UnlockableCommonWalletChain.bitcoin), (ChainID.pearl, .pearl)] {
                        let wallets = try await session.web3Store.wallets.chainUnavailableWallets(chainID: id)
                        guard !wallets.isEmpty else {
                            continue
                        }
                        let hasSecret = try await session.client.secrets { secrets in
                            if wallets.contains(where: { $0.category.knownCase == .classic }) {
                                return true
                            }
                            guard let data = try secrets.data(for: .importedWalletMnemonics) else {
                                return false
                            }
                            let entries = try PropertyListDecoder().decode([String: EncryptedBIP39Mnemonics].self, from: data)
                            return wallets.contains { entries[$0.walletID] != nil }
                        }
                        if hasSecret {
                            result = .requiresUnlock(chain)
                            break
                        }
                    }
                    self?.walletChainCheck = result
                    self?.showWallet()
                } catch {
                    self?.walletChainCheck = .pending
                    if !MixinClientError.isLifecycleInterruption(error) {
                        showAutoHiddenHud(style: .error, text: error.localizedDescription)
                    }
                }
            }
            return false
        case .checking:
            return false
        case .requiresUnlock(let chain):
            let unlock = UnlockCommonWalletChainsNavigationController(session: session, content: chain)
            unlock.onSuccess = { [weak self] in
                self?.walletChainCheck = .ready
                self?.selectWallet()
            }
            present(unlock, animated: true)
            return false
        case .ready:
            break
        }
        
        let defaults = session.client.userDefaults.wallet
        if let date = defaults[.lastPINVerifiedDate] {
            if -date.timeIntervalSinceNow <= defaults[.periodicPINVerificationInterval] {
                return true
            }
        } else {
            defaults[.periodicPINVerificationInterval] = PeriodicPINVerificationInterval.min
        }
        let validator = PINValidationViewController(
            session: session,
            tips: nil,
            onSuccess: { [weak self] _ in
                self?.selectWallet()
            },
            onFailed: { [weak self] in
                guard let self, selectedViewController === walletNavigationController else {
                    return
                }
                selectedViewController = chatNavigationController
                handleTabSelection()
            },
        )
        present(validator, animated: true)
        return false
    }
    
    private func selectWallet() {
        guard selectedViewController !== walletNavigationController else {
            return
        }
        selectedViewController = walletNavigationController
        handleTabSelection()
    }
    
    private func handleTabSelection() {
        guard let selectedViewController else {
            return
        }
        viewControllers?.filter { viewController in
            viewController != selectedViewController
        }.forEach { viewController in
            (viewController as? UINavigationController)?.popToRootViewController(animated: false)
        }
        if selectedViewController === exploreMoreNavigationController {
            exploreMoreNavigationController.tabBarItem.badgeValue = nil
            session.badges.markViewed(.moreTab)
        }
    }
    
}

extension HomeTabBarController: UITabBarControllerDelegate {
    
    func tabBarController(
        _ tabBarController: UITabBarController,
        shouldSelect viewController: UIViewController,
    ) -> Bool {
        let method: String
        switch viewController {
        case chatNavigationController:
            method = "chats"
        case walletNavigationController:
            method = "wallets"
        case marketNavigationController:
            method = "markets"
        case exploreMoreNavigationController:
            method = "more"
        default:
            return false
        }
        EventReporting.report(event: .homeTabSwitch, tags: ["method": method])
        if viewController === walletNavigationController {
            return shouldSelectWallet()
        }
        return viewController.tabBarItem.isEnabled
    }
    
    func tabBarController(
        _ tabBarController: UITabBarController,
        didSelect viewController: UIViewController,
    ) {
        handleTabSelection()
    }
    
}
