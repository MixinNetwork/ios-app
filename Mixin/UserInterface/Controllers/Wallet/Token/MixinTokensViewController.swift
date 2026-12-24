import UIKit
import MixinClient
import MixinFoundation

final class MixinTokensViewController: TokensViewController {
    
    private var overview: WalletOverview?
    private var overviewTray: WalletOverview.Tray?
    private var tokens: [MixinTokenItem]?
    private var earningAvailableAssetIDs: Set<String> = []
    
    private var overviewActionHandler: PrivacyWalletOverviewActionHandler?
    private var pendingDepositObserver: PrivacyWalletPendingDepositObserver?
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        navigationItem.titleView = WalletIdentifyingNavigationTitleView(
            title: R.string.localizable.assets(),
            wallet: .privacy
        )
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(
                image: R.image.ic_title_more(),
                style: .plain,
                target: self,
                action: #selector(presentMoreMenu(_:))
            ),
            UIBarButtonItem(
                image: R.image.ic_title_search(),
                style: .plain,
                target: self,
                action: #selector(presentSearch(_:))
            ),
        ]
        collectionView.dataSource = self
        collectionView.delegate = self
        
        overviewActionHandler = PrivacyWalletOverviewActionHandler(
            session: self.session,
            tradeSource: .tokenList,
            responder: self
        )
        let pendingDepositObserver = PrivacyWalletPendingDepositObserver(client: session.client)
        pendingDepositObserver.delegate = self
        pendingDepositObserver.reloadPendingDeposits()
        self.pendingDepositObserver = pendingDepositObserver
        
        let notificationCenter: NotificationCenter = .default
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: UserStore.Tokens.didChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: UserStore.Chains.didChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: UserStore.Tokens.visibilityDidChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: UTXOService.balanceDidUpdateNotification,
            object: nil
        )
        reloadData()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        pendingDepositObserver?.reloadPendingDeposits()
    }
    
    @objc private func reloadData() {
        Task { [weak self, session] in
            do {
                let tokensValue = try await session.client.visibleUSDBalance()
                let btcPrice = try await session.client.usdPrice(assetID: AssetID.btc)
                let overview = WalletOverview(
                    currency: session.client.fiatCurrency,
                    tokensValue: tokensValue,
                    perpsValue: 0,
                    cashValue: 0,
                    earnValue: 0,
                    btcPrice: btcPrice
                )
                let tokens = try await session.client.tokenItems(
                    hidden: false,
                    includesZeroBalanceItems: true,
                    limit: nil
                )
                let products: [EarnProduct] = try await session.client.properties.jsonObject(forKey: .earnProducts) ?? []
                let earningAvailableAssetIDs = Set(products.map(\.assetID))
                var sections: [Section] = [.overview]
                if tokens.isEmpty {
                    sections.append(.emptyIndicator)
                } else {
                    sections.append(.tokens)
                }
                guard let self else {
                    return
                }
                self.sections = sections
                self.overview = overview
                self.tokens = tokens
                self.earningAvailableAssetIDs = earningAvailableAssetIDs
                self.collectionView.reloadData()
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokensViewController")
            }
        }
    }
    
    @objc private func presentSearch(_ sender: Any) {
        let modelController = PrivacyWalletSearchModelController(session: session)
        modelController.delegate = self
        let search = WalletSearchViewController(session: session, modelController: modelController)
        navigationController?.pushViewController(search, animated: true)
    }
    
    @objc private func presentMoreMenu(_ sender: Any) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.all_transactions(), style: .default, handler: { (_) in
            let history = MixinTransactionHistoryViewController(session: self.session, type: nil)
            self.navigationController?.pushViewController(history, animated: true)
            EventReporting.report(event: .allTransactions, tags: ["source": "token_list"])
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.hidden_assets(), style: .default, handler: { (_) in
            self.navigationController?.pushViewController(HiddenMixinTokensViewController(session: self.session), animated: true)
        }))
        if #available(iOS 26.0, *), let source = sender as? UIBarButtonItem {
            sheet.popoverPresentationController?.sourceItem = source
        } else {
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        }
        present(sheet, animated: true, completion: nil)
    }
    
}

extension MixinTokensViewController: UICollectionViewDataSource {
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch sections[section] {
        case .overview:
            1
        case .tokens:
            tokens?.count ?? 0
        case .emptyIndicator:
            1
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch sections[indexPath.section] {
        case .overview:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.wallet_overview, for: indexPath)!
            cell.load(overview: overview)
            cell.load(action: .general, badges: session.badges)
            cell.load(tray: overviewTray)
            cell.delegate = overviewActionHandler
            return cell
        case .tokens:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.token, for: indexPath)!
            if let token = tokens?[indexPath.item] {
                let availableForEarning = earningAvailableAssetIDs.contains(token.assetID)
                cell.load(token: token, availableForEarning: availableForEarning, currency: session.client.fiatCurrency)
            }
            return cell
        case .emptyIndicator:
            return collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.no_token_indicator, for: indexPath)!
        }
    }
    
}

extension MixinTokensViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch sections[indexPath.section] {
        case .overview, .emptyIndicator:
            break
        case .tokens:
            guard let token = tokens?[indexPath.item] else {
                return
            }
            let viewController = MixinTokenViewController(session: session, token: token)
            navigationController?.pushViewController(viewController, animated: true)
            EventReporting.report(event: .assetDetail, tags: ["wallet": "main", "source": "token_list"])
        }
    }
    
}

extension MixinTokensViewController: PrivacyWalletPendingDepositObserver.Delegate {
    
    func privacyWalletPendingDepositObserver(
        _ observer: PrivacyWalletPendingDepositObserver,
        didUpdateWith tokens: [MixinToken],
        snapshots: [SafeSnapshot]
    ) {
        if snapshots.isEmpty {
            overviewTray = nil
        } else {
            overviewTray = .pendingDeposits(tokens: tokens, snapshots: snapshots)
        }
        if let sectionIndex = sections.firstIndex(of: .overview) {
            collectionView.performBatchUpdates {
                let sections = IndexSet(integer: sectionIndex)
                collectionView.reloadSections(sections)
            }
        }
    }
    
}

extension MixinTokensViewController: PrivacyWalletSearchModelController.Delegate {
    
    func privacyWalletSearchModelController(
        _ controller: PrivacyWalletSearchModelController,
        didSelectToken token: MixinTokenItem,
    ) {
        guard token.isDisplayable else {
            return
        }
        let controller = MixinTokenViewController(session: session, token: token)
        navigationController?.pushViewController(controller, animated: true)
        Task { [session] in
            do {
                try await session.client.tokens.save(token.token)
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokensViewController")
            }
        }
        EventReporting.report(event: .assetDetail, tags: ["wallet": "main", "source": "wallet_search"])
    }
    
}
