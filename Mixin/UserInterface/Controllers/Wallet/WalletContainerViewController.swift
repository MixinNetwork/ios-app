import UIKit
import MixinClient

final class WalletContainerViewController: UIViewController {
    
    private weak var viewController: UIViewController?
    
    private let session: SignedInSession
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let selection = session.client.userDefaults.wallet[.lastSelectedWalletRawValue]
        switch Wallet.Identifier(rawValue: selection) {
        case .common(let id):
            Task {
                do {
                    if let wallet = try await session.web3Store.wallets.wallet(id: id) {
                        load(child: CommonWalletViewController(session: session, wallet: wallet))
                    } else {
                        load(child: PrivacyWalletViewController(session: session))
                    }
                } catch {
                    session.client.logs.reportWalletError(error, category: "WalletContainerViewController")
                    load(child: PrivacyWalletViewController(session: session))
                }
            }
        case .privacy, .safe, .none:
            load(child: PrivacyWalletViewController(session: session))
        }
        session.managedTasks.submit(ReloadMarketAlertsTask())
    }
    
    func switchToWalletSummary(animated: Bool) {
        guard let wallet = viewController as? WalletViewController else {
            return
        }
        wallet.onTitleChange = nil
        self.viewController = nil
        let summary = WalletSummaryViewController(session: session)
        
        wallet.willMove(toParent: nil)
        addChild(summary)
        summary.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        summary.view.frame = CGRect(
            x: -view.bounds.width,
            y: 0,
            width: view.bounds.width,
            height: view.bounds.height
        )
        updateNavigationItem(from: summary, animated: animated)
        transition(
            from: wallet,
            to: summary,
            duration: animated ? 0.5 : 0,
            options: .overdampedCurve,
            animations: {
                summary.view.frame = self.view.bounds
            },
            completion: { _ in
                wallet.removeFromParent()
                summary.didMove(toParent: self)
                self.viewController = summary
            },
        )
    }
    
    func switchToWallet(_ wallet: Wallet) {
        guard let summary = viewController as? WalletSummaryViewController else {
            return
        }
        session.client.userDefaults.wallet[.lastSelectedWalletRawValue] = wallet.identifier.rawValue
        
        self.viewController = nil
        let viewController: WalletViewController
        switch wallet {
        case .privacy, .safe:
            viewController = PrivacyWalletViewController(session: session)
        case .common(let wallet):
            viewController = CommonWalletViewController(session: session, wallet: wallet)
        }
        summary.willMove(toParent: nil)
        addChild(viewController)
        viewController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        viewController.view.frame = view.bounds
        updateNavigationItem(from: viewController, animated: true)
        transition(
            from: summary,
            to: viewController,
            duration: 0.5,
            options: .overdampedCurve,
            animations: {
                self.view.bringSubviewToFront(summary.view)
                summary.view.frame.origin.x = -self.view.bounds.width
            },
            completion: { _ in
                summary.removeFromParent()
                viewController.didMove(toParent: self)
                self.viewController = viewController
            },
        )
    }
    
    private func load(child: UIViewController) {
        addChild(child)
        view.addSubview(child.view)
        child.view.snp.makeEdgesEqualToSuperview()
        child.didMove(toParent: self)
        self.viewController = child
        updateNavigationItem(from: child, animated: false)
    }
    
    private func updateNavigationItem(
        from child: UIViewController,
        animated: Bool,
    ) {
        let sourceItem = child.navigationItem
        if let wallet = child as? WalletViewController {
            wallet.onTitleChange = { [weak self] title in
                self?.navigationItem.title = title ?? ""
            }
        }
        let update = {
            self.navigationItem.title = sourceItem.title ?? ""
            self.navigationItem.titleView = sourceItem.titleView
            self.navigationItem.leftBarButtonItems = sourceItem.leftBarButtonItems
            self.navigationItem.rightBarButtonItems = sourceItem.rightBarButtonItems
            self.navigationItem.hidesBackButton = sourceItem.hidesBackButton
            self.navigationItem.backBarButtonItem = sourceItem.backBarButtonItem
        }
        guard animated, let navigationBar = navigationController?.navigationBar else {
            UIView.performWithoutAnimation(update)
            return
        }
        UIView.transition(
            with: navigationBar,
            duration: 0.5,
            options: [.transitionCrossDissolve, .overdampedCurve],
            animations: {
                UIView.performWithoutAnimation(update)
            },
            completion: nil,
        )
    }
    
}
