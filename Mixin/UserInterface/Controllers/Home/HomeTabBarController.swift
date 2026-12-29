import UIKit
import MixinServices

final class HomeTabBarController: UITabBarController {
    
    enum InitialTab {
        case chat
        case wallet
    }
    
    private let chatNavigationController: HomeNavigationController
    private let homeViewController: HomeViewController
    
    private let walletNavigationController: HomeNavigationController
    private let walletContainerViewController: WalletContainerViewController
    
    private let marketNavigationController: HomeNavigationController
    private let marketDashboardViewController: MarketDashboardViewController
    
    private let exploreMoreNavigationController: HomeNavigationController
    private let exploreMoreViewController: ExploreMoreViewController
    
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
    
    private lazy var unlockableWalletChain: UnlockableCommonWalletChain? = {
        func isUnlockable(_ wallet: Web3Wallet) -> Bool {
            guard wallet.hasSecret() else {
                return false
            }
            let paths = Web3AddressDAO.shared
                .addresses(walletID: wallet.walletID)
                .compactMap(\.path)
            return (try? SequentialWalletPathGenerator.walletIndex(paths: paths)) != nil
        }
        if Web3WalletDAO.shared
            .chainUnavailableWallets(chainID: ChainID.bitcoin)
            .contains(where: isUnlockable)
        {
            return .bitcoin
        }
        if Web3WalletDAO.shared
            .chainUnavailableWallets(chainID: ChainID.pearl)
            .contains(where: isUnlockable)
        {
            return .pearl
        }
        if Web3WalletDAO.shared
            .chainUnavailableWallets(chainID: ChainID.tron)
            .contains(where: isUnlockable)
        {
            return .tron
        }
        return nil
    }()
    
    private var pendingInitialWalletValidation: Bool
    
    init(initialTab: InitialTab) {
        let homeViewController = R.storyboard.home.home()!
        let walletContainerViewController = WalletContainerViewController()
        let marketDashboardViewController = MarketDashboardViewController()
        let exploreMoreViewController = ExploreMoreViewController()
        
        self.homeViewController = homeViewController
        self.chatNavigationController = HomeNavigationController(
            rootViewController: homeViewController,
        )
        
        self.walletContainerViewController = walletContainerViewController
        self.walletNavigationController = HomeNavigationController(
            rootViewController: walletContainerViewController,
        )
        
        self.marketDashboardViewController = marketDashboardViewController
        self.marketNavigationController = HomeNavigationController(
            rootViewController: marketDashboardViewController,
        )
        
        self.exploreMoreViewController = exploreMoreViewController
        self.exploreMoreNavigationController = HomeNavigationController(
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
        if pendingInitialWalletValidation {
            selectedViewController = walletNavigationController
        }
        handleTabSelection()
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadItemBadges),
            name: BadgeManager.viewedNotification,
            object: nil
        )
        reloadItemBadges()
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
        let controller = SearchMarketViewController()
        controller.search(keyword: keyword)
        marketNavigationController.pushViewController(controller, animated: animated)
    }
    
    @objc private func reloadItemBadges() {
        if BadgeManager.shared.hasViewed(identifier: .moreTab) {
            exploreMoreNavigationController.tabBarItem.badgeValue = nil
        } else {
            exploreMoreNavigationController.tabBarItem.badgeValue = "●"
        }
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
            BadgeManager.shared.setHasViewed(identifier: .moreTab)
        }
    }
    
    private func shouldSelectWallet() -> Bool {
        guard presentedViewController == nil else {
            return false
        }
        
        if let unlockableWalletChain {
            let unlock = UnlockCommonWalletChainsNavigationController(content: unlockableWalletChain)
            unlock.onSuccess = { [weak self] in
                guard let self else {
                    return
                }
                self.unlockableWalletChain = nil
                self.selectWallet()
            }
            present(unlock, animated: true)
            return false
        }
        
        let shouldValidatePIN: Bool
        if let date = AppGroupUserDefaults.Wallet.lastPINVerifiedDate {
            shouldValidatePIN = -date.timeIntervalSinceNow > AppGroupUserDefaults.Wallet.periodicPinVerificationInterval
        } else {
            AppGroupUserDefaults.Wallet.periodicPinVerificationInterval = PeriodicPinVerificationInterval.min
            shouldValidatePIN = true
        }
        if shouldValidatePIN {
            let validator = PINValidationViewController(
                onSuccess: { [weak self] _ in
                    self?.selectWallet()
                },
                onFailed: { [weak self] in
                    guard let self, self.selectedViewController === self.walletNavigationController else {
                        return
                    }
                    self.selectedViewController = self.chatNavigationController
                    self.handleTabSelection()
                },
            )
            present(validator, animated: true)
            return false
        }
        
        return true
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
        reporter.report(event: .homeTabSwitch, tags: ["method": method])
        return viewController !== walletNavigationController || shouldSelectWallet()
    }
    
    func tabBarController(
        _ tabBarController: UITabBarController,
        didSelect viewController: UIViewController,
    ) {
        handleTabSelection()
    }
    
}
