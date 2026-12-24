import UIKit
import MixinClient
import Combine
import OrderedCollections
import MixinFoundation
import GRDB

final class PrivacyWalletViewController: WalletViewController {
    
    private let dataLoadingQueue = DispatchQueue(label: "one.mixin.messenger.PrivacyWallet")
    private lazy var positionDiscoveryLoader = PerpetualPositionLoader(
        session: session,
        walletID: session.client.userID
    )
    
    private var hasAssetInLegacyNetwork = false
    private var tokens: OrderedDictionary<String, MixinTokenItem> = [:]
    private var earningAvailableAssetIDs: Set<String> = []
    private var collectibles: OrderedDictionary<String, InscriptionOutput> = [:]
    private var transactions: OrderedDictionary<String, SafeSnapshotItem> = [:]
    
    private var pendingDepositObserver: PrivacyWalletPendingDepositObserver?
    private var perpsPositionLoader: PerpetualPositionLoader?
    private var perpsTopMoverLoader: PerpetualMarketLoader?
    
    private var reloadingPublisher: Set<AnyCancellable> = []
    
    private weak var walletSwitchBadgeView: BadgeDotView?
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        title = R.string.localizable.privacy_wallet()
        titleLabel.text = R.string.localizable.privacy_wallet()
        titleInfoStackView.setCustomSpacing(6, after: titleLabel)
        addIconIntoTitleView(image: R.image.privacy_wallet())
        if !session.badges.hasViewed(.walletSwitch) {
            let badge = BadgeDotView()
            titleView.addSubview(badge)
            badge.snp.makeConstraints { make in
                make.centerY.equalTo(self.walletSwitchImageView.snp.centerY).offset(-8)
                make.leading.equalTo(self.walletSwitchImageView.snp.trailing).offset(-2)
            }
            walletSwitchBadgeView = badge
        }
        
        overviewAction = .general
        self.walletActionHandler = PrivacyWalletOverviewActionHandler(
            session: self.session,
            tradeSource: .walletHome,
            responder: self
        )
        let pendingDepositObserver = PrivacyWalletPendingDepositObserver(client: session.client)
        pendingDepositObserver.delegate = self
        self.pendingDepositObserver = pendingDepositObserver
        collectionView.delegate = self
        
        let reloadingPublishers = [
            UserStore.Tokens.didChangeNotification,
            UserStore.Chains.didChangeNotification,
            UserStore.Tokens.visibilityDidChangeNotification,
            UTXOService.balanceDidUpdateNotification,
            UserStore.SafeSnapshots.didSaveNotification,
            UserStore.Inscriptions.didSaveCollectionNotification,
            RefreshInscriptionTask.didFinishNotification,
            UserStore.Outputs.didSignOutputNotification,
            UserStore.Outputs.didInsertInscriptionOutputsNotification,
        ].map { name in
            NotificationCenter.default.publisher(for: name)
        }
        Publishers.MergeMany(reloadingPublishers)
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.reloadData()
            }
            .store(in: &reloadingPublisher)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadPerpsPositions),
            name: PerpsPositionDAO.perpsPositionDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadPerpsTopMovers),
            name: PerpsMarketDAO.marketsDidUpdateNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadEarnAccount(_:)),
            name: RefreshEarnProductTask.didUpdateNotification,
            object: nil
        )
        
        reloadData()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        session.managedTasks.submit(RefreshAllTokensTask())
        session.managedTasks.submit(SyncSafeSnapshotTask())
        Task {
            do {
                hasAssetInLegacyNetwork = try await session.client.read { db in
                    try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM assets WHERE CAST(balance AS REAL) > 0)") ?? false
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "PrivacyWalletViewController")
            }
        }
        session.managedTasks.submit(SyncOutputsTask())
        pendingDepositObserver?.reloadPendingDeposits()
        if let loader = perpsPositionLoader {
            loader.start()
        } else {
            positionDiscoveryLoader.reload()
        }
        perpsTopMoverLoader?.start()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        perpsPositionLoader?.stop()
        perpsTopMoverLoader?.stop()
    }
    
    override func switchFromWallets(_ sender: Any) {
        walletSwitchBadgeView?.removeFromSuperview()
        super.switchFromWallets(sender)
    }
    
    override func searchAction(_ sender: Any) {
        let modelController = PrivacyWalletSearchModelController(session: session)
        modelController.delegate = self
        let search = WalletSearchViewController(session: session, modelController: modelController)
        navigationController?.pushViewController(search, animated: true)
    }
    
    override func moreAction(_ sender: Any) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.all_transactions(), style: .default, handler: { (_) in
            let history = MixinTransactionHistoryViewController(session: self.session, type: nil)
            self.navigationController?.pushViewController(history, animated: true)
            EventReporting.report(event: .allTransactions, tags: ["source": "wallet_home"])
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.hidden_assets(), style: .default, handler: { (_) in
            self.navigationController?.pushViewController(HiddenMixinTokensViewController(session: self.session), animated: true)
        }))
        if hasAssetInLegacyNetwork {
            sheet.addAction(UIAlertAction(title: R.string.localizable.legacy_network(), style: .default, handler: performAssetMigration(_:)))
        }
        if #available(iOS 26.0, *), let source = sender as? UIBarButtonItem {
            sheet.popoverPresentationController?.sourceItem = source
        } else {
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        }
        present(sheet, animated: true, completion: nil)
    }
    
    override func configure(tokenCell: TokenCell, withTokenOf assetID: String) {
        guard let token = tokens[assetID] else {
            return
        }
        let availableForEarning = earningAvailableAssetIDs.contains(assetID)
        tokenCell.load(token: token, availableForEarning: availableForEarning, currency: session.client.fiatCurrency)
    }
    
    override func configure(collectibleCell: WalletCollectibleCell, withCollectibleOf outputID: String) {
        guard let collectible = collectibles[outputID] else {
            return
        }
        collectibleCell.load(item: collectible)
    }
    
    override func configure(transactionCell: TransactionCell, withTransactionOf id: String) {
        guard let snapshot = transactions[id] else {
            return
        }
        transactionCell.load(snapshot: snapshot)
    }
    
    override func reload(cashAccount: CashAccount?) {
        let old = self.cashAccount
        let new = cashAccount
        
        self.cashAccount = new
        switch (old, new) {
        case let (_, .some(new)):
            overview?.update(cashValue: new.decimalBalance)
            var snapshot = dataSource.snapshot()
            if snapshot.itemIdentifiers.contains(.overview) {
                snapshot.reconfigureItems([.overview])
            }
            insertOrUpdate(vasItem: .cash, into: &snapshot)
            dataSource.apply(snapshot, animatingDifferences: false)
        case (.some, .none):
            overview?.update(cashValue: 0)
            var snapshot = dataSource.snapshot()
            if snapshot.itemIdentifiers.contains(.overview) {
                snapshot.reconfigureItems([.overview])
            }
            snapshot.deleteItems([.cash])
            let remainingIdentifiers = snapshot.itemIdentifiers(inSection: .valueAddedServices)
            if remainingIdentifiers.isEmpty {
                snapshot.deleteSections([.valueAddedServices])
            } else {
                snapshot.reloadItems(remainingIdentifiers)
            }
            dataSource.apply(snapshot, animatingDifferences: false)
        case (.none, .none):
            break
        }
    }
    
    override func reload(earnAccount: EarnAccount) {
        self.earnAccount = earnAccount
        self.earningAvailableAssetIDs = earnAccount.availableAssetIDs
        overview?.update(earnValue: earnAccount.usdBalance)
        var snapshot = dataSource.snapshot()
        if snapshot.itemIdentifiers.contains(.overview) {
            snapshot.reconfigureItems([.overview])
        }
        insertOrUpdate(vasItem: .earn, into: &snapshot)
        if snapshot.sectionIdentifiers.contains(.tokens) {
            snapshot.reconfigureItems(
                snapshot.itemIdentifiers(inSection: .tokens)
            )
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }
    
    override func viewAllTokens() {
        let tokens = MixinTokensViewController(session: session)
        navigationController?.pushViewController(tokens, animated: true)
    }
    
    override func viewAllCollectibles() {
        let collectibles = CollectiblesViewController(session: session)
        navigationController?.pushViewController(collectibles, animated: true)
    }
    
    override func viewAllTransactions() {
        let transactionHistory = MixinTransactionHistoryViewController(session: session, type: nil)
        navigationController?.pushViewController(transactionHistory, animated: true)
        EventReporting.report(event: .allTransactions, tags: ["source": "wallet_home"])
    }
    
    override func viewPerps() {
        UserOperationAnalytics.tradeSource = .walletHome
        let trade = TradeViewController(
            session: session,
            wallet: .privacy,
            trading: .perpetualFutures,
            sendAssetID: nil,
            receiveAssetID: nil,
            referral: nil
        )
        guard let trade else {
            return
        }
        withAccountRecoveryChecked(session: session) { [weak self] in
            self?.navigationController?.pushViewController(trade, animated: true)
        }
    }
    
    @objc private func reloadEarnAccount(_ notification: Notification) {
        guard let products = notification.userInfo?[RefreshEarnProductTask.UserInfoKey.products] as? [EarnProduct] else {
            return
        }
        Task {
            do {
                let account = try await EarnAccount(client: session.client, products: products)
                self.reload(earnAccount: account)
            } catch {
                session.client.logs.reportWalletError(error, category: "PrivacyWalletViewController")
            }
        }
    }
    
    @objc private func reloadData() {
        let displayItemsCount = itemsCount
        let hasMoreDeterminatingItemsCount = itemsCount + 1
        Task { [session, weak self, perpsTopMoversCount] in
            do {
                var snapshot = DataSourceSnapshot()
                
                let tokensValue = try await session.client.visibleUSDBalance()
                let currency = session.client.fiatCurrency
                let formattedTokensValue = CurrencyFormatter.localizedString(
                    from: tokensValue * currency.decimalRate,
                    format: .fiatMoneyPrecision,
                    sign: .never,
                    symbol: .currencySymbol(currency)
                )
                let perpsValue = try await session.perpsStore.positions.positionValue()
                let btcPrice = try await session.client.usdPrice(assetID: AssetID.btc)
                let cashAccount: CashAccount? = try await session.client.properties.jsonObject(forKey: .cashAccount)
                let earnProducts: [EarnProduct]? = try await session.client.properties.jsonObject(forKey: .earnProducts)
                let earnAccount = try await EarnAccount(client: session.client, products: earnProducts ?? [])
                let overview = WalletOverview(
                    currency: currency,
                    tokensValue: tokensValue,
                    perpsValue: perpsValue.decimalValue,
                    cashValue: cashAccount?.decimalBalance ?? 0,
                    earnValue: earnAccount.usdBalance,
                    btcPrice: btcPrice
                )
                
                let remoteBanners = try await AppBanner.loadFromCache(
                    client: session.client,
                    placement: .wallet,
                    chainIDs: nil,
                )
                
                let tokens = try await session.client.tokenItems(
                    hidden: false,
                    includesZeroBalanceItems: true,
                    limit: hasMoreDeterminatingItemsCount,
                )
                let hasMoreToken = tokens.count > displayItemsCount
                let hasPositiveBalanceToken = tokens.contains { item in
                    item.decimalBalance > 0
                }
                let displayTokens = tokens
                    .prefix(displayItemsCount)
                    .reduce(into: OrderedDictionary()) { result, item in
                        result[item.assetID] = item
                    }
                
                let collectibles: [InscriptionOutput] = try await session.client.inscriptionOutputs(
                    hash: nil,
                    keyword: nil,
                    limit: hasMoreDeterminatingItemsCount,
                )
                let hasMoreCollectibles = collectibles.count > displayItemsCount
                let displayCollectibles = collectibles
                    .prefix(displayItemsCount)
                    .reduce(into: OrderedDictionary()) { result, item in
                        result[item.output.id] = item
                    }
                
                let transactions: [SafeSnapshotItem] = try await session.client.recentSnapshots(
                    assetID: nil,
                    pending: nil,
                    limit: hasMoreDeterminatingItemsCount,
                )
                let displayTransactions = transactions
                    .prefix(displayItemsCount)
                    .reduce(into: OrderedDictionary()) { result, item in
                        result[item.id] = item
                    }
                let hasTransaction = !transactions.isEmpty
                let hasMoreTransactions = transactions.count > displayItemsCount
                
                let perpsPositions = try await session.perpsStore.positions.positionItems()
                let hasMorePerpsPositions = perpsPositions.count > displayItemsCount
                let displayPerpsPositions = perpsPositions
                    .prefix(displayItemsCount)
                    .reduce(into: OrderedDictionary()) { result, position in
                        result[position.positionID] = PerpetualPositionViewModel(
                            wallet: .privacy,
                            position: position
                        )
                    }
                let perpsTopMovers: OrderedDictionary<String, PerpetualMarketViewModel>
                if hasPositiveBalanceToken || !collectibles.isEmpty || hasTransaction {
                    snapshot.appendSections([.overview])
                    snapshot.appendItems([.overview], toSection: .overview)
                } else {
                    snapshot.appendSections([.emptyWalletInstruction])
                    snapshot.appendItems([.emptyWalletInstruction], toSection: .emptyWalletInstruction)
                }
                if perpsPositions.isEmpty {
                    perpsTopMovers = try await session.perpsStore.markets.availableTopMovers(
                        count: perpsTopMoversCount
                    ).reduce(into: OrderedDictionary()) { result, market in
                        result[market.marketID] = PerpetualMarketViewModel(market: market)
                    }
                } else {
                    perpsTopMovers = [:]
                    snapshot.appendSections([.perpsPositions])
                    snapshot.appendItems(
                        displayPerpsPositions.values.map({ Item.perpsPosition(positionID: $0.position.positionID) }),
                        toSection: .perpsPositions
                    )
                }
                if !tokens.isEmpty {
                    snapshot.appendSections([.tokens])
                    snapshot.appendItems(
                        displayTokens.values.map({ Item.token(assetID: $0.assetID) }),
                        toSection: .tokens
                    )
                }
                if hasTransaction {
                    snapshot.appendSections([.transactions])
                    snapshot.appendItems(
                        displayTransactions.values.map({ Item.transaction(id: $0.id) }),
                        toSection: .transactions
                    )
                }
                if !perpsTopMovers.isEmpty {
                    snapshot.appendSections([.perpsTopMovers])
                    snapshot.appendItems(
                        perpsTopMovers.values.map({ Item.perpsTopMover(marketID: $0.market.marketID) }),
                        toSection: .perpsTopMovers
                    )
                }
                if !displayCollectibles.isEmpty {
                    snapshot.appendSections([.collectibles])
                    snapshot.appendItems(
                        displayCollectibles.values.map({ Item.collectible(outputID: $0.output.id) }),
                        toSection: .collectibles
                    )
                }
                
                snapshot.appendSections([.support, .benefit])
                snapshot.appendItems(
                    [.support(.contactUs), .support(.helpCenter)],
                    toSection: .support
                )
                snapshot.appendItems(
                    [.benefit(.privacyWallet)],
                    toSection: .benefit
                )
                
                guard let self = self else {
                    return
                }
                self.overview = overview
                
                self.tokens = displayTokens
                self.tokensValue = formattedTokensValue
                self.hasMoreTokens = hasMoreToken
                
                self.collectibles = displayCollectibles
                self.hasMoreCollectibles = hasMoreCollectibles
                
                self.transactions = displayTransactions
                self.hasMoreTransactions = hasMoreTransactions
                
                self.perpsValue = perpsValue
                self.perpsPositions = displayPerpsPositions
                self.perpsPositionsCount = perpsPositions.count
                self.hasMorePerpsPositions = hasMorePerpsPositions
                self.perpsTopMovers = perpsTopMovers
                self.cashAccount = cashAccount
                self.earnAccount = earnAccount
                self.earningAvailableAssetIDs = earnAccount.availableAssetIDs
                
                self.insertReferralSection(into: &snapshot)
                if cashAccount != nil {
                    self.insertOrUpdate(vasItem: .cash, into: &snapshot)
                }
                self.insertOrUpdate(vasItem: .earn, into: &snapshot)
                self.applySnapshot(snapshot, remoteBanners: remoteBanners, mode: .reloadData)
                
                self.reloadBannersIfAllowed(chainIDs: nil)
                self.reloadCashAccount()
                session.managedTasks.submit(RefreshEarnProductTask())
                
                if !perpsPositions.isEmpty {
                    let positionLoader: PerpetualPositionLoader
                    if let loader = self.perpsPositionLoader {
                        positionLoader = loader
                    } else {
                        positionLoader = PerpetualPositionLoader(session: self.session, walletID: self.session.client.userID)
                        self.perpsPositionLoader = positionLoader
                    }
                    if self.isViewAppearing {
                        positionLoader.start()
                    }
                    self.perpsTopMoverLoader?.stop()
                    self.perpsTopMoverLoader = nil
                } else if !perpsTopMovers.isEmpty {
                    let topMoverLoader: PerpetualMarketLoader
                    if let loader = self.perpsTopMoverLoader {
                        topMoverLoader = loader
                    } else {
                        topMoverLoader = PerpetualMarketLoader(
                            session: self.session,
                            request: .multiple(.all),
                            timeInterval: 3
                        )
                        self.perpsTopMoverLoader = topMoverLoader
                    }
                    if self.isViewAppearing {
                        topMoverLoader.start()
                    }
                    self.perpsPositionLoader?.stop()
                    self.perpsPositionLoader = nil
                } else {
                    self.perpsPositionLoader?.stop()
                    self.perpsPositionLoader = nil
                    self.perpsTopMoverLoader?.stop()
                    self.perpsTopMoverLoader = nil
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "PrivacyWalletViewController")
            }
        }
    }
    
    @objc private func reloadPerpsPositions() {
        let snapshot = dataSource.snapshot()
        guard snapshot.sectionIdentifiers.contains(.perpsPositions) else {
            // New position incoming
            reloadData()
            return
        }
        let displayItemsCount = itemsCount
        Task { [session, weak self] in
            do {
                let perpsPositions = try await session.perpsStore.positions.positionItems()
                guard !perpsPositions.isEmpty else {
                    self?.reloadData()
                    return
                }
                let perpsValue = try await session.perpsStore.positions.positionValue()
                let hasMorePerpsPositions = perpsPositions.count > displayItemsCount
                let displayPerpsPositions = perpsPositions
                    .prefix(displayItemsCount)
                    .reduce(into: OrderedDictionary()) { result, position in
                        result[position.positionID] = PerpetualPositionViewModel(
                            wallet: .privacy,
                            position: position
                        )
                    }
                guard let self else {
                    return
                }
                var snapshot = self.dataSource.snapshot()
                if snapshot.sectionIdentifiers.contains(.perpsPositions) {
                    self.overview?.update(perpsValue: perpsValue.decimalValue)
                    self.perpsValue = perpsValue
                    self.perpsPositions = displayPerpsPositions
                    self.perpsPositionsCount = perpsPositions.count
                    self.hasMorePerpsPositions = hasMorePerpsPositions
                    if snapshot.sectionIdentifiers.contains(.overview) {
                        snapshot.reconfigureItems([.overview])
                    }
                    snapshot.deleteItems(
                        snapshot.itemIdentifiers(inSection: .perpsPositions)
                    )
                    let newItems = displayPerpsPositions.values.map { viewModel in
                        Item.perpsPosition(positionID: viewModel.position.positionID)
                    }
                    snapshot.appendItems(newItems, toSection: .perpsPositions)
                    snapshot.reloadItems(newItems)
                    snapshot.reloadSections([.perpsPositions])
                    self.dataSource.apply(snapshot, animatingDifferences: false, completion: nil)
                } else {
                    self.reloadData()
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "PrivacyWalletViewController")
            }
        }
    }
    
    @objc private func reloadPerpsTopMovers() {
        let snapshot = dataSource.snapshot()
        guard snapshot.sectionIdentifiers.contains(.perpsTopMovers) else {
            return
        }
        Task { [session, perpsTopMoversCount, weak self] in
            do {
                let perpsTopMovers = try await session.perpsStore.markets.availableTopMovers(
                    count: perpsTopMoversCount
                ).reduce(into: OrderedDictionary()) { result, market in
                    result[market.marketID] = PerpetualMarketViewModel(market: market)
                }
                guard let self else {
                    return
                }
                var snapshot = self.dataSource.snapshot()
                guard snapshot.sectionIdentifiers.contains(.perpsTopMovers) else {
                    return
                }
                self.perpsTopMovers = perpsTopMovers
                snapshot.deleteItems(
                    snapshot.itemIdentifiers(inSection: .perpsTopMovers)
                )
                let newItems = perpsTopMovers.values.map { topMover in
                    Item.perpsTopMover(marketID: topMover.market.marketID)
                }
                snapshot.appendItems(newItems, toSection: .perpsTopMovers)
                snapshot.reconfigureItems(newItems)
                self.dataSource.apply(snapshot, animatingDifferences: false, completion: nil)
            } catch {
                session.client.logs.reportWalletError(error, category: "PrivacyWalletViewController")
            }
        }
    }
    
    private func performAssetMigration(_ sender: Any) {
        let botUserID = "84c9dfb1-bfcf-4cb4-8404-cc5a1354005b"
        let conversationID = UUID.uniqueObjectIDString(sorting: [session.client.userID, botUserID])
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task {
            do {
                let response = try await session.client.refreshUserProfile(id: botUserID)
                hud.hide()
                if let app = try await session.client.apps.fetch(userID: botUserID),
                   let navigationController = UIApplication.shared.homeNavigationController
                {
                    navigationController.pushWebViewController(
                        context: .init(conversationID: conversationID, app: app, isAppVerified: response.isVerified)
                    )
                }
            } catch {
                hud.set(style: .error, text: R.string.localizable.network_connection_lost())
                hud.scheduleAutoHidden()
            }
        }
    }
    
}

extension PrivacyWalletViewController: UICollectionViewDelegate {
    
    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if let item = dataSource.itemIdentifier(for: indexPath),
           case let .collectible(outputID) = item,
           let collectible = collectibles[outputID],
           collectible.inscription == nil,
           !collectible.inscriptionHash.isEmpty
        {
            session.managedTasks.submit(RefreshInscriptionTask(hash: collectible.inscriptionHash))
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else {
            return
        }
        switch item {
        case .overview, .emptyWalletInstruction, .referral, .benefit:
            break
        case let .banner(banner, _):
            bannerController.handleSelection(of: banner)
        case .cash:
            UIApplication.shared.homeNavigationController?.presentCashPage()
        case .earn:
            UIApplication.shared.homeNavigationController?.presentEarnPage()
        case .perpsPosition(let positionID):
            Task {
                do {
                    if let viewModel = perpsPositions[positionID],
                       let market = try await session.perpsStore.markets.market(marketID: viewModel.position.marketID)
                    {
                        let viewModel = PerpetualMarketViewModel(market: market)
                        let market = PerpetualMarketViewController(
                            session: session,
                            wallet: .privacy,
                            viewModel: viewModel,
                        )
                        EventReporting.report(
                            event: .marketDetail,
                            tags: ["type": "perps", "source": "wallet_home"]
                        )
                        navigationController?.pushViewController(market, animated: true)
                    }
                } catch {
                    session.client.logs.reportWalletError(error, category: "PrivacyWalletViewController")
                }
            }
        case .token(let assetID):
            if let token = tokens[assetID] {
                let viewController = MixinTokenViewController(session: session, token: token)
                navigationController?.pushViewController(viewController, animated: true)
                EventReporting.report(event: .assetDetail, tags: ["wallet": "main", "source": "wallet_home"])
            }
        case .collectible(let outputID):
            if let collectible = collectibles[outputID] {
                let preview = InscriptionViewController(session: session, output: collectible)
                navigationController?.pushViewController(preview, animated: true)
            }
        case .transaction(let id):
            guard let transaction = transactions[id] else {
                return
            }
            Task { [session] in
                do {
                    guard let token = try await session.client.tokenItem(assetID: transaction.snapshot.assetID) else {
                        return
                    }
                    let viewController = try await SafeSnapshotViewController(
                        session: session,
                        token: token,
                        snapshot: transaction,
                    )
                    navigationController?.pushViewController(viewController, animated: true)
                    EventReporting.report(event: .transactionDetail, tags: ["source": "wallet_home"])
                } catch {
                    session.client.logs.reportWalletError(error, category: "PrivacyWalletViewController")
                }
            }
        case .perpsTopMover(let marketID):
            if let viewModel = perpsTopMovers[marketID] {
                let market = PerpetualMarketViewController(
                    session: session,
                    wallet: .privacy,
                    viewModel: viewModel,
                )
                EventReporting.report(
                    event: .marketDetail,
                    tags: ["type": "perps", "source": "wallet_home"]
                )
                navigationController?.pushViewController(market, animated: true)
            }
        case .support(let support):
            request(support: support)
        }
    }
    
}

extension PrivacyWalletViewController: PrivacyWalletPendingDepositObserver.Delegate {
    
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
        var snapshot = dataSource.snapshot()
        if snapshot.itemIdentifiers.contains(.overview) {
            snapshot.reconfigureItems([.overview])
            dataSource.apply(snapshot, animatingDifferences: false)
        } else {
            reloadData()
        }
    }
    
}

extension PrivacyWalletViewController: TransactionCell.Delegate {
    
    func transactionCellDidSelectIcon(_ cell: TransactionCell) {
        guard
            let indexPath = collectionView.indexPath(for: cell),
            let item = dataSource.itemIdentifier(for: indexPath),
            case let .transaction(id) = item,
            let userID = transactions[id]?.opponentUserID
        else {
            return
        }
        Task {
            do {
                if let user = try await session.client.users.fetchItem(id: userID) {
                    let profile = UserProfileViewController(session: session, user: user)
                    present(profile, animated: true, completion: nil)
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "PrivacyWalletViewController")
            }
        }
    }
    
}

extension PrivacyWalletViewController: PrivacyWalletSearchModelController.Delegate {
    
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
                session.client.logs.reportWalletError(error, category: "PrivacyWalletViewController")
            }
        }
        EventReporting.report(event: .assetDetail, tags: ["wallet": "main", "source": "wallet_search"])
    }
    
}
