import UIKit
import MixinClient

final class TradeMoreMenuViewController: UIViewController {
    
    private enum Item {
        case swapOrders
        case limitOrders
        case perpetualActivity
        case perpsPro
    }
    
    let session: SignedInSession
    
    private let wallet: Wallet
    private let sections: [[Item]]
    
    private weak var collectionView: UICollectionView!
    
    private var pendingSwapOrdersCount: Int?
    private var pendingLimitOrdersCount: Int?
    
    init(session: SignedInSession, wallet: Wallet) {
        self.session = session
        self.wallet = wallet
        self.sections = switch wallet {
        case .privacy:
            [
                [.swapOrders, .limitOrders],
                [.perpetualActivity],
                [.perpsPro],
            ]
        case .common, .safe:
            [
                [.swapOrders, .limitOrders],
            ]
        }
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        navigationItem.standardAppearance = .backgroundSecondaryColored
        navigationItem.scrollEdgeAppearance = .backgroundSecondaryColored
        navigationItem.compactAppearance = .backgroundSecondaryColored
        navigationItem.compactScrollEdgeAppearance = .backgroundSecondaryColored
        let titleView = TradeTitleView(wallet: wallet)
        titleView.alignment = .leading
        let titleItem = UIBarButtonItem(customView: titleView)
        if #available(iOS 26.0, *) {
            titleItem.hidesSharedBackground = true
        }
        navigationItem.leftBarButtonItem = titleItem
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(close(_:))
        )
        view.backgroundColor = R.color.background_secondary()
        
        let layout = UICollectionViewCompositionalLayout { [sections] sectionIndex, environment in
            let section: NSCollectionLayoutSection
            switch sections[sectionIndex].first {
            case .swapOrders, .limitOrders, .perpetualActivity:
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(64),
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: itemSize, subitems: [item])
                section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 0, trailing: 16)
            case .perpsPro:
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(323),
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: itemSize, subitems: [item])
                section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 36, leading: 16, bottom: 0, trailing: 16)
            case .none:
                return nil
            }
            let background = NSCollectionLayoutDecorationItem.background(
                elementKind: SectionBackgroundView.CornerRadius.large.rawValue
            )
            background.contentInsets = section.contentInsets
            section.decorationItems = [background]
            return section
        }
        layout.register(
            SectionBackgroundView.self,
            forDecorationViewOfKind: SectionBackgroundView.CornerRadius.large.rawValue
        )
        let collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.backgroundColor = R.color.background_secondary()
        collectionView.alwaysBounceVertical = true
        collectionView.register(R.nib.tradeOrderCategoryCell)
        collectionView.register(R.nib.perpsProCell)
        collectionView.dataSource = self
        collectionView.delegate = self
        view.addSubview(collectionView)
        collectionView.snp.makeEdgesEqualToSuperview()
        self.collectionView = collectionView
        
        Task { [session] in
            do {
                let walletID = wallet.tradingWalletID(userID: session.client.userID)
                let orders = session.web3Store.orders
                let swaps = try await orders.openOrdersCount(walletID: walletID, type: .swap)
                let limits = try await orders.openOrdersCount(walletID: walletID, type: .limit)
                pendingSwapOrdersCount = swaps == 0 ? nil : swaps
                pendingLimitOrdersCount = limits == 0 ? nil : limits
                collectionView.reloadData()
            } catch {
                session.client.logs.reportWalletError(error, category: "TradeMoreMenuViewController")
            }
        }
    }
    
    @objc private func close(_ sender: Any) {
        presentingViewController?.dismiss(animated: true)
    }
    
}

extension TradeMoreMenuViewController: UICollectionViewDataSource {
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let item = sections[indexPath.section][indexPath.item]
        let title: String
        let subtitle: String?
        switch item {
        case .swapOrders:
            title = R.string.localizable.trade_swap_orders()
            subtitle = pendingSwapOrdersCount.map { count in
                R.string.localizable.trade_order_pending_count(count)
            }
        case .limitOrders:
            title = R.string.localizable.trade_limit_orders()
            subtitle = pendingLimitOrdersCount.map { count in
                R.string.localizable.trade_order_pending_count(count)
            }
        case .perpetualActivity:
            title = R.string.localizable.trade_perpetual_activity()
            subtitle = nil
        case .perpsPro:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: R.reuseIdentifier.perps_pro,
                for: indexPath
            )!
            cell.delegate = self
            return cell
        }
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: R.reuseIdentifier.trade_order_category,
            for: indexPath
        )!
        cell.titleLabel.text = title
        cell.subtitleLabel.text = subtitle
        return cell
    }
    
}

extension TradeMoreMenuViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let next: UIViewController
        switch sections[indexPath.section][indexPath.item] {
        case .swapOrders:
            next = TradeOrdersViewController(session: session, wallet: wallet, type: .swap, status: nil)
        case .limitOrders:
            next = TradeOrdersViewController(session: session, wallet: wallet, type: .limit, status: nil)
        case .perpetualActivity:
            next = PerpetualActivitiesViewController(session: session, wallet: wallet)
        case .perpsPro:
            return
        }
        presentingViewController?.dismiss(animated: true) {
            UIApplication.shared.homeNavigationController?.pushViewController(next, animated: true)
        }
    }
    
}

extension TradeMoreMenuViewController: PerpsProCell.Delegate {
    
    func perpsProCellDidSelectEnter(_ cell: PerpsProCell) {
        presentingViewController?.dismiss(animated: true) {
            self.session.urlRouter.open(.perpsPro, from: .other)
            EventReporting.report(
                event: .tradeProClick,
                tags: ["source": "trade_more_menu"]
            )
        }
    }
    
}
