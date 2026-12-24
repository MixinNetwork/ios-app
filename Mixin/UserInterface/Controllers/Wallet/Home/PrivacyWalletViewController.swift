import UIKit
import Combine
import OrderedCollections
import MixinServices

final class PrivacyWalletViewController: WalletViewController {
    
    private let dataLoadingQueue = DispatchQueue(label: "one.mixin.messenger.PrivacyWallet")
    private let positionDiscoveryLoader = PerpetualPositionLoader(
        walletID: Wallet.privacy.tradingWalletID
    )
    
    private var hasAssetInLegacyNetwork = false
    private var tokens: OrderedDictionary<String, MixinTokenItem> = [:]
    private var earningAvailableAssetIDs: Set<String> = []
    private var collectibles: OrderedDictionary<String, InscriptionOutput> = [:]
    private var transactions: OrderedDictionary<String, SafeSnapshotItem> = [:]
    
    private var pendingDepositObserver: PrivacyWalletPendingDepositObserver?
    private var perpsPositionLoader: PerpetualPositionLoader?
    private var perpsTopMoverLoader: PerpetualMarketLoader?
    private var privacyOverviewActionHandler: PrivacyWalletOverviewActionHandler?
    private var balanceChartState = PrivacyWalletOverviewCell.BalanceChartState(
        canExpand: false,
        isExpanded: AppGroupUserDefaults.Wallet.isBalanceChartExpanded,
        selectedRange: WalletBalanceHistoryRepository.shared.selectedRange(
            for: LoginManager.shared.account?.userID ?? ""
        ),
        chartMode: AppGroupUserDefaults.Wallet.balanceChartMode,
        isChartLoading: false,
        todayChange: nil,
        sparklineValues: [],
        detailData: nil,
        showsCategoryBreakdown: true,
    )
    
    private var reloadingPublisher: Set<AnyCancellable> = []
    private var isScrubbingBalanceChart = false
    private var needsReloadAfterScrub = false
    private var needsOverviewRefreshAfterScrub = false
    private var needsPerpsTopMoversReloadAfterScrub = false
    
    private weak var walletSwitchBadgeView: BadgeDotView?
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        title = R.string.localizable.privacy_wallet()
        titleLabel.text = R.string.localizable.privacy_wallet()
        titleInfoStackView.setCustomSpacing(6, after: titleLabel)
        addIconIntoTitleView(image: R.image.privacy_wallet())
        if !BadgeManager.shared.hasViewed(identifier: .walletSwitch) {
            let badge = BadgeDotView()
            titleView.addSubview(badge)
            badge.snp.makeConstraints { make in
                make.centerY.equalTo(self.walletSwitchImageView.snp.centerY).offset(-8)
                make.leading.equalTo(self.walletSwitchImageView.snp.trailing).offset(-2)
            }
            walletSwitchBadgeView = badge
        }
        
        overviewAction = .general
        let actionHandler = PrivacyWalletOverviewActionHandler(
            tradeSource: .walletHome,
            responder: self
        )
        self.walletActionHandler = actionHandler
        self.privacyOverviewActionHandler = actionHandler
        let pendingDepositObserver = PrivacyWalletPendingDepositObserver(delegationQueue: dataLoadingQueue)
        pendingDepositObserver.delegate = self
        self.pendingDepositObserver = pendingDepositObserver
        collectionView.register(
            PrivacyWalletOverviewCell.self,
            forCellWithReuseIdentifier: PrivacyWalletOverviewCell.reuseIdentifier
        )
        collectionView.delegate = self
        
        let reloadingPublishers = [
            TokenDAO.tokensDidChangeNotification,
            ChainDAO.chainsDidChangeNotification,
            TokenExtraDAO.tokenVisibilityDidChangeNotification,
            UTXOService.balanceDidUpdateNotification,
            SafeSnapshotDAO.snapshotDidSaveNotification,
            InscriptionDAO.didSaveCollectionNotification,
            RefreshInscriptionJob.didFinishNotification,
            OutputDAO.didSignOutputNotification,
            OutputDAO.didInsertInscriptionOutputsNotification,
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
            name: RefreshEarnProductJob.earnProductsDidUpdateNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBalanceHistoryDidUpdate(_:)),
            name: SyncPrivacyBalanceHistoryJob.didUpdateNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBalancePriceSyncDidFinish(_:)),
            name: SyncPrivacyBalancePriceHistoryJob.didFinishNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadData),
            name: Currency.currentCurrencyDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMarketColorDidChange),
            name: AppGroupUserDefaults.User.marketColorAppearanceDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleApplicationDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        
        reloadData()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let jobs = [
            RefreshAssetsJob(request: .allAssets),
            RefreshAllTokensJob(),
            SyncSafeSnapshotJob(),
            SyncOutputsJob()
        ]
        for job in jobs {
            ConcurrentJobQueue.shared.addJob(job: job)
        }
        if !syncSharedBalanceChartSelection() {
            scheduleBalanceHistoryRefresh(forcePriceRefresh: false, reconfigureOverview: true)
        }
        DispatchQueue.global().async {
            let hasAssetInLegacyNetwork = AssetDAO.shared.hasPositiveBalancedAssets()
            DispatchQueue.main.async {
                self.hasAssetInLegacyNetwork = hasAssetInLegacyNetwork
            }
        }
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
        isScrubbingBalanceChart = false
        needsReloadAfterScrub = false
        needsOverviewRefreshAfterScrub = false
        needsPerpsTopMoversReloadAfterScrub = false
        perpsPositionLoader?.stop()
        perpsTopMoverLoader?.stop()
    }
    
    override func switchFromWallets(_ sender: Any) {
        walletSwitchBadgeView?.removeFromSuperview()
        super.switchFromWallets(sender)
    }
    
    override func searchAction(_ sender: Any) {
        let modelController = PrivacyWalletSearchModelController()
        modelController.delegate = self
        let search = WalletSearchViewController(modelController: modelController)
        navigationController?.pushViewController(search, animated: true)
    }
    
    override func moreAction(_ sender: Any) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.all_transactions(), style: .default, handler: { (_) in
            let history = MixinTransactionHistoryViewController(type: nil)
            self.navigationController?.pushViewController(history, animated: true)
            reporter.report(event: .allTransactions, tags: ["source": "wallet_home"])
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.hidden_assets(), style: .default, handler: { (_) in
            self.navigationController?.pushViewController(HiddenMixinTokensViewController(), animated: true)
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
    
    override func dequeueOverviewCell(at indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: PrivacyWalletOverviewCell.reuseIdentifier,
            for: indexPath
        ) as! PrivacyWalletOverviewCell
        cell.load(
            overview: overview,
            tray: overviewTray,
            balanceChartState: balanceChartState
        )
        cell.delegate = self
        return cell
    }
    
    override func configure(tokenCell: TokenCell, withTokenOf assetID: String) {
        guard let token = tokens[assetID] else {
            return
        }
        let availableForEarning = earningAvailableAssetIDs.contains(assetID)
        tokenCell.load(token: token, availableForEarning: availableForEarning)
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
            if isScrubbingBalanceChart {
                needsReloadAfterScrub = true
                return
            }
            var snapshot = dataSource.snapshot()
            if snapshot.itemIdentifiers.contains(.overview) {
                snapshot.reconfigureItems([.overview])
            }
            insertOrUpdate(vasItem: .cash, into: &snapshot)
            dataSource.apply(snapshot, animatingDifferences: false)
        case (.some, .none):
            overview?.update(cashValue: 0)
            if isScrubbingBalanceChart {
                needsReloadAfterScrub = true
                return
            }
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
        if isScrubbingBalanceChart {
            needsReloadAfterScrub = true
            return
        }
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
        let tokens = MixinTokensViewController()
        navigationController?.pushViewController(tokens, animated: true)
    }
    
    override func viewAllCollectibles() {
        let collectibles = CollectiblesViewController()
        navigationController?.pushViewController(collectibles, animated: true)
    }
    
    override func viewAllTransactions() {
        let transactionHistory = MixinTransactionHistoryViewController(type: nil)
        navigationController?.pushViewController(transactionHistory, animated: true)
        reporter.report(event: .allTransactions, tags: ["source": "wallet_home"])
    }
    
    override func viewPerps() {
        UserOperationAnalytics.tradeSource = .walletHome
        let trade = TradeViewController(
            wallet: .privacy,
            trading: .perpetualFutures,
            sendAssetID: nil,
            receiveAssetID: nil,
            referral: nil
        )
        guard let trade else {
            return
        }
        withAccountRecoveryChecked { [weak self] in
            self?.navigationController?.pushViewController(trade, animated: true)
        }
    }
    
    @objc private func reloadEarnAccount(_ notification: Notification) {
        guard let products = notification.userInfo?[RefreshEarnProductJob.UserInfoKey.products] as? [EarnProduct] else {
            return
        }
        let account = EarnAccount(products: products)
        DispatchQueue.main.async {
            self.reload(earnAccount: account)
        }
    }
    
    @objc private func reloadData() {
        if isScrubbingBalanceChart {
            needsReloadAfterScrub = true
            return
        }
        let displayItemsCount = itemsCount
        let hasMoreDeterminatingItemsCount = itemsCount + 1
        let isExpanded = AppGroupUserDefaults.Wallet.isBalanceChartExpanded
        let selectedRange = balanceChartState.selectedRange
        dataLoadingQueue.async { [weak self, perpsTopMoversCount] in
            var snapshot = DataSourceSnapshot()
            
            let chartSnapshot = self?.fetchBalanceChartSnapshot(
                isExpanded: isExpanded,
                selectedRange: selectedRange
            )
            
            let tokensValue = TokenDAO.shared.usdBalanceSum(includesHiddenTokens: false)
            let formattedTokensValue = CurrencyFormatter.localizedString(
                from: tokensValue * Currency.current.decimalRate,
                format: .fiatMoneyPrecision,
                sign: .never,
                symbol: .currencySymbol
            )
            let perpsValue = PerpsPositionDAO.shared.positionValue()
            let btcPrice = TokenDAO.shared.usdPrice(assetID: AssetID.btc)
            let cashAccount = PropertiesDAO.shared.jsonObject(
                forKey: .cashAccount,
                type: CashAccount.self
            )
            let earnProducts = PropertiesDAO.shared.jsonObject(
                forKey: .earnProducts,
                type: [EarnProduct].self
            )
            let earnAccount = EarnAccount(products: earnProducts ?? [])
            let overview = WalletOverview(
                tokensValue: tokensValue,
                perpsValue: perpsValue.decimalValue,
                cashValue: cashAccount?.decimalBalance ?? 0,
                earnValue: earnAccount.usdBalance,
                btcPrice: btcPrice
            )
            
            let remoteBanners = AppBanner.loadFromCache(
                placement: .wallet,
                chainIDs: nil,
            )
            
            let tokens = TokenDAO.shared.notHiddenTokens(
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
            
            let collectibles = InscriptionDAO.shared.allInscriptionOutputs(
                collectionHash: nil,
                sortedBy: .recent,
                limit: hasMoreDeterminatingItemsCount,
            )
            let hasMoreCollectibles = collectibles.count > displayItemsCount
            let displayCollectibles = collectibles
                .prefix(displayItemsCount)
                .reduce(into: OrderedDictionary()) { result, item in
                    result[item.output.id] = item
                }
            
            let transactions = SafeSnapshotDAO.shared.snapshots(
                filter: .init(),
                order: .newest,
                limit: hasMoreDeterminatingItemsCount
            )
            let displayTransactions = transactions
                .prefix(displayItemsCount)
                .reduce(into: OrderedDictionary()) { result, item in
                    result[item.id] = item
                }
            let hasTransaction = !transactions.isEmpty
            let hasMoreTransactions = transactions.count > displayItemsCount
            
            let perpsPositions = PerpsPositionDAO.shared.positionItems()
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
                perpsTopMovers = PerpsMarketDAO.shared.availableTopMovers(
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
            
            DispatchQueue.main.async {
                guard let self = self else {
                    return
                }
                if self.isScrubbingBalanceChart {
                    self.needsReloadAfterScrub = true
                    return
                }
                self.overview = overview
                if let chartSnapshot {
                    self.applyChartSnapshot(chartSnapshot, forRange: selectedRange)
                }
                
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
                ConcurrentJobQueue.shared.addJob(
                    job: RefreshEarnProductJob(notificationQueue: .global())
                )
                
                if !perpsPositions.isEmpty {
                    let positionLoader: PerpetualPositionLoader
                    if let loader = self.perpsPositionLoader {
                        positionLoader = loader
                    } else {
                        positionLoader = PerpetualPositionLoader(walletID: Wallet.privacy.tradingWalletID)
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
            }
        }
    }
    
    @objc private func reloadPerpsPositions() {
        if isScrubbingBalanceChart {
            needsReloadAfterScrub = true
            return
        }
        let snapshot = dataSource.snapshot()
        guard snapshot.sectionIdentifiers.contains(.perpsPositions) else {
            // New position incoming
            reloadData()
            return
        }
        let displayItemsCount = itemsCount
        dataLoadingQueue.async { [weak self] in
            let perpsPositions = PerpsPositionDAO.shared.positionItems()
            guard !perpsPositions.isEmpty else {
                DispatchQueue.main.async {
                    self?.reloadData()
                }
                return
            }
            let perpsValue = PerpsPositionDAO.shared.positionValue()            
            let hasMorePerpsPositions = perpsPositions.count > displayItemsCount
            let displayPerpsPositions = perpsPositions
                .prefix(displayItemsCount)
                .reduce(into: OrderedDictionary()) { result, position in
                    result[position.positionID] = PerpetualPositionViewModel(
                        wallet: .privacy,
                        position: position
                    )
                }
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                if self.isScrubbingBalanceChart {
                    self.needsReloadAfterScrub = true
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
                    self.dataSource.apply(snapshot, animatingDifferences: false)
                } else {
                    self.reloadData()
                }
            }
        }
    }
    
    @objc private func reloadPerpsTopMovers() {
        if isScrubbingBalanceChart {
            needsPerpsTopMoversReloadAfterScrub = true
            return
        }
        let snapshot = dataSource.snapshot()
        guard snapshot.sectionIdentifiers.contains(.perpsTopMovers) else {
            return
        }
        dataLoadingQueue.async { [perpsTopMoversCount, weak self] in
            let perpsTopMovers = PerpsMarketDAO.shared.availableTopMovers(
                count: perpsTopMoversCount
            ).reduce(into: OrderedDictionary()) { result, market in
                result[market.marketID] = PerpetualMarketViewModel(market: market)
            }
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                if self.isScrubbingBalanceChart {
                    self.needsPerpsTopMoversReloadAfterScrub = true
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
                self.dataSource.apply(snapshot, animatingDifferences: false)
            }
        }
    }
    
    @objc private func handleBalanceHistoryDidUpdate(_ notification: Notification) {
        reloadData()
        let didSchedulePreSync = (notification.userInfo?[SyncPrivacyBalanceHistoryJob.UserInfoKey.didSchedulePreSync] as? Bool) ?? false
        if didSchedulePreSync && balanceChartState.selectedRange == SyncPrivacyBalancePriceHistoryJob.preSyncDefaultRange {
            return
        }
        ConcurrentJobQueue.shared.addJob(
            job: SyncPrivacyBalancePriceHistoryJob(
                range: balanceChartState.selectedRange,
                forceRefresh: false
            )
        )
    }
    
    @objc private func handleBalancePriceSyncDidFinish(_ notification: Notification) {
        let finishedRange = notification.userInfo?[SyncPrivacyBalancePriceHistoryJob.UserInfoKey.range] as? BalanceHistoryRange
        let didUpdate = (notification.userInfo?[SyncPrivacyBalancePriceHistoryJob.UserInfoKey.didUpdate] as? Bool) ?? false
        let wasLoading = balanceChartState.isChartLoading
        if finishedRange == balanceChartState.selectedRange {
            balanceChartState.isChartLoading = false
        }
        if didUpdate {
            let isExpanded = AppGroupUserDefaults.Wallet.isBalanceChartExpanded
            let selectedRange = balanceChartState.selectedRange
            guard finishedRange == selectedRange || finishedRange == .day || !balanceChartState.canExpand else {
                return
            }
            dataLoadingQueue.async { [weak self] in
                guard let self else {
                    return
                }
                let chartSnapshot = self.fetchBalanceChartSnapshot(
                    isExpanded: isExpanded,
                    selectedRange: selectedRange
                )
                DispatchQueue.main.async {
                    self.applyChartSnapshot(chartSnapshot, forRange: selectedRange)
                    self.refreshOverviewCell(animated: false)
                }
            }
        } else if wasLoading && balanceChartState.isExpanded && finishedRange == balanceChartState.selectedRange {
            refreshOverviewCell(animated: false)
        }
    }
    
    @objc private func handleMarketColorDidChange() {
        refreshOverviewCell(animated: false)
    }
    
    @objc private func handleApplicationDidBecomeActive() {
        if !syncSharedBalanceChartSelection() {
            scheduleBalanceHistoryRefresh(forcePriceRefresh: false, reconfigureOverview: true)
        }
    }
    
    private func fetchBalanceChartSnapshot(
        isExpanded: Bool,
        selectedRange: BalanceHistoryRange,
    ) -> WalletBalanceHistoryRepository.PrivacyBalanceChartSnapshot {
        let userID = LoginManager.shared.account?.userID ?? ""
        return WalletBalanceHistoryRepository.shared.loadLocalPrivacyChartSnapshot(
            userID: userID,
            isExpanded: isExpanded,
            selectedRange: selectedRange,
        )
    }
    
    private func applyChartSnapshot(
        _ chartSnapshot: WalletBalanceHistoryRepository.PrivacyBalanceChartSnapshot,
        forRange selectedRange: BalanceHistoryRange,
    ) {
        balanceChartState.todayChange = chartSnapshot.todayChange
        if balanceChartState.selectedRange == selectedRange {
            balanceChartState.sparklineValues = chartSnapshot.sparklineValues
        }
        balanceChartState.canExpand = chartSnapshot.canExpand
        if !chartSnapshot.canExpand {
            balanceChartState.isExpanded = false
            balanceChartState.isChartLoading = false
            balanceChartState.sparklineValues = []
            balanceChartState.detailData = nil
        } else {
            balanceChartState.isExpanded = AppGroupUserDefaults.Wallet.isBalanceChartExpanded
            if !balanceChartState.isExpanded {
                balanceChartState.isChartLoading = false
            }
            if balanceChartState.selectedRange == selectedRange, let detailData = chartSnapshot.detailData {
                balanceChartState.detailData = detailData
            }
        }
    }
    
    private func refreshOverviewCell(animated: Bool) {
        if isScrubbingBalanceChart {
            needsOverviewRefreshAfterScrub = true
            return
        }
        if let indexPath = dataSource.indexPath(for: .overview),
           let cell = collectionView.cellForItem(at: indexPath) as? PrivacyWalletOverviewCell
        {
            cell.load(
                overview: overview,
                tray: overviewTray,
                balanceChartState: balanceChartState
            )
            let updateLayout = {
                self.collectionView.performBatchUpdates(nil)
                cell.contentView.layoutIfNeeded()
            }
            if animated {
                UIView.animate(withDuration: 0.25, animations: updateLayout)
            } else {
                UIView.performWithoutAnimation(updateLayout)
            }
        } else {
            var snapshot = dataSource.snapshot()
            guard snapshot.itemIdentifiers.contains(.overview) else {
                return
            }
            snapshot.reconfigureItems([.overview])
            dataSource.apply(snapshot, animatingDifferences: animated)
        }
    }
    
    private func syncSharedBalanceChartSelection() -> Bool {
        let userID = LoginManager.shared.account?.userID ?? ""
        let sharedRange = WalletBalanceHistoryRepository.shared.selectedRange(for: userID)
        let sharedMode = AppGroupUserDefaults.Wallet.balanceChartMode
        let sharedExpanded = AppGroupUserDefaults.Wallet.isBalanceChartExpanded
        let targetExpanded = balanceChartState.canExpand ? sharedExpanded : balanceChartState.isExpanded
        let rangeChanged = balanceChartState.selectedRange != sharedRange
        let modeChanged = balanceChartState.chartMode != sharedMode
        let expandedChanged = balanceChartState.isExpanded != targetExpanded
        guard rangeChanged || modeChanged || expandedChanged else {
            return false
        }
        balanceChartState.selectedRange = sharedRange
        balanceChartState.chartMode = sharedMode
        balanceChartState.isExpanded = targetExpanded
        if !targetExpanded {
            balanceChartState.isChartLoading = false
        }
        if rangeChanged || (expandedChanged && targetExpanded) {
            balanceChartState.isChartLoading = false
            if rangeChanged {
                balanceChartState.detailData = nil
            }
            dataLoadingQueue.async { [weak self] in
                guard let self else {
                    return
                }
                let chartSnapshot = self.fetchBalanceChartSnapshot(
                    isExpanded: targetExpanded,
                    selectedRange: sharedRange
                )
                DispatchQueue.main.async {
                    guard self.balanceChartState.selectedRange == sharedRange,
                          AppGroupUserDefaults.Wallet.isBalanceChartExpanded == sharedExpanded
                    else {
                        return
                    }
                    self.applyChartSnapshot(chartSnapshot, forRange: sharedRange)
                    self.scheduleBalanceHistoryRefresh(forcePriceRefresh: false, reconfigureOverview: false)
                    self.refreshOverviewCell(animated: false)
                }
            }
            return true
        }
        refreshOverviewCell(animated: false)
        return false
    }
    
    private func scheduleBalanceHistoryRefresh(
        forcePriceRefresh: Bool,
        reconfigureOverview: Bool,
    ) {
        let targetRange = balanceChartState.selectedRange
        let isExpanded = balanceChartState.isExpanded
        SyncPrivacyBalanceHistoryJob.scheduleIfNeeded()
        let priceJob: SyncPrivacyBalancePriceHistoryJob = if isExpanded {
            SyncPrivacyBalancePriceHistoryJob(range: targetRange, forceRefresh: forcePriceRefresh)
        } else {
            SyncPrivacyBalancePriceHistoryJob.preSyncAll()
        }
        let added = ConcurrentJobQueue.shared.addJob(job: priceJob)
        if isExpanded && balanceChartState.canExpand {
            let jobID = SyncPrivacyBalancePriceHistoryJob.jobID(range: targetRange)
            let exists = ConcurrentJobQueue.shared.isExistJob(jodId: jobID)
            let previousLoading = balanceChartState.isChartLoading
            let nextLoading = !balanceChartState.hasRenderableChart
                && ReachabilityManger.shared.isReachable
                && (added || exists)
            balanceChartState.isChartLoading = nextLoading
            if reconfigureOverview && previousLoading != nextLoading {
                refreshOverviewCell(animated: false)
            }
        }
    }
    
    private func performAssetMigration(_ sender: Any) {
        let botUserID = "84c9dfb1-bfcf-4cb4-8404-cc5a1354005b"
        let conversationID = ConversationDAO.shared.makeConversationId(userId: myUserId, ownerUserId: botUserID)
        let hud = Hud()
        hud.show(style: .busy, text: "")
        UserAPI.showUser(userId: botUserID) { response in
            switch response {
            case let .success(response):
                hud.hide()
                UserDAO.shared.updateUsers(users: [response])
                if let app = response.app,
                   let navigationController = UIApplication.shared.homeNavigationController
                {
                    navigationController.pushWebViewController(
                        context: .init(conversationID: conversationID, app: app, isAppVerified: response.isVerified)
                    )
                }
            case .failure:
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
            let refreshInscription = RefreshInscriptionJob(
                inscriptionHash: collectible.inscriptionHash
            )
            ConcurrentJobQueue.shared.addJob(job: refreshInscription)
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
            if let viewModel = perpsPositions[positionID],
               let market = PerpsMarketDAO.shared.market(marketID: viewModel.position.marketID)
            {
                let viewModel = PerpetualMarketViewModel(market: market)
                let market = PerpetualMarketViewController(
                    wallet: .privacy,
                    viewModel: viewModel,
                )
                reporter.report(
                    event: .marketDetail,
                    tags: ["type": "perps", "source": "wallet_home"]
                )
                navigationController?.pushViewController(market, animated: true)
            }
        case .token(let assetID):
            if let token = tokens[assetID] {
                let viewController = MixinTokenViewController(token: token)
                navigationController?.pushViewController(viewController, animated: true)
                reporter.report(event: .assetDetail, tags: ["wallet": "main", "source": "wallet_home"])
            }
        case .collectible(let outputID):
            if let collectible = collectibles[outputID] {
                let preview = InscriptionViewController(output: collectible)
                navigationController?.pushViewController(preview, animated: true)
            }
        case .transaction(let id):
            if let transaction = transactions[id],
               let viewController = SafeSnapshotViewController(snapshot: transaction)
            {
                navigationController?.pushViewController(viewController, animated: true)
                reporter.report(event: .transactionDetail, tags: ["source": "wallet_home"])
            }
        case .perpsTopMover(let marketID):
            if let viewModel = perpsTopMovers[marketID] {
                let market = PerpetualMarketViewController(
                    wallet: .privacy,
                    viewModel: viewModel,
                )
                reporter.report(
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
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            if snapshots.isEmpty {
                self.overviewTray = nil
            } else {
                self.overviewTray = .pendingDeposits(tokens: tokens, snapshots: snapshots)
            }
            var snapshot = self.dataSource.snapshot()
            if snapshot.itemIdentifiers.contains(.overview) {
                if self.isScrubbingBalanceChart {
                    self.needsOverviewRefreshAfterScrub = true
                } else {
                    snapshot.reconfigureItems([.overview])
                    self.dataSource.apply(snapshot, animatingDifferences: false)
                }
            } else {
                self.reloadData()
            }
        }
    }
    
}

extension PrivacyWalletViewController: TransactionCell.Delegate {
    
    func transactionCellDidSelectIcon(_ cell: TransactionCell) {
        guard
            let indexPath = collectionView.indexPath(for: cell),
            let item = dataSource.itemIdentifier(for: indexPath),
            case let .transaction(id) = item,
            let userID = transactions[id]?.opponentUserID,
            let user = UserDAO.shared.getUser(userId: userID)
        else {
            return
        }
        let profile = UserProfileViewController(user: user)
        present(profile, animated: true, completion: nil)
    }
    
}

extension PrivacyWalletViewController: PrivacyWalletOverviewCell.Delegate {
    
    func privacyWalletOverviewCellDidToggleExpanded(_ cell: PrivacyWalletOverviewCell) {
        isScrubbingBalanceChart = false
        if balanceChartState.isExpanded {
            balanceChartState.isExpanded = false
            balanceChartState.isChartLoading = false
            AppGroupUserDefaults.Wallet.isBalanceChartExpanded = false
            if let indexPath = dataSource.indexPath(for: .overview),
               let overviewCell = collectionView.cellForItem(at: indexPath) as? PrivacyWalletOverviewCell
            {
                overviewCell.prepareAnimatedCollapse(
                    overview: overview,
                    balanceChartState: balanceChartState
                )
                UIView.animate(
                    withDuration: 0.28,
                    delay: 0,
                    usingSpringWithDamping: 1.0,
                    initialSpringVelocity: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction],
                    animations: {
                        overviewCell.applyExpandedLayout(isExpanded: false)
                        self.collectionView.performBatchUpdates(nil)
                        overviewCell.contentView.layoutIfNeeded()
                    },
                    completion: { _ in
                        overviewCell.finishExpandedTransition(isExpanded: self.balanceChartState.isExpanded)
                    }
                )
            } else {
                refreshOverviewCell(animated: false)
            }
            return
        }
        
        guard balanceChartState.canExpand else {
            return
        }
        balanceChartState.isExpanded = true
        AppGroupUserDefaults.Wallet.isBalanceChartExpanded = true
        let targetRange = balanceChartState.selectedRange
        dataLoadingQueue.async { [weak self] in
            guard let self else {
                return
            }
            let chartSnapshot = self.fetchBalanceChartSnapshot(
                isExpanded: true,
                selectedRange: targetRange
            )
            DispatchQueue.main.async {
                self.applyChartSnapshot(chartSnapshot, forRange: targetRange)
                guard self.balanceChartState.canExpand, self.balanceChartState.isExpanded else {
                    self.refreshOverviewCell(animated: false)
                    return
                }
                self.scheduleBalanceHistoryRefresh(forcePriceRefresh: false, reconfigureOverview: false)
                if let indexPath = self.dataSource.indexPath(for: .overview),
                   let overviewCell = self.collectionView.cellForItem(at: indexPath) as? PrivacyWalletOverviewCell
                {
                    overviewCell.prepareAnimatedExpand(
                        overview: self.overview,
                        tray: self.overviewTray,
                        balanceChartState: self.balanceChartState
                    )
                    UIView.animate(
                        withDuration: 0.28,
                        delay: 0,
                        usingSpringWithDamping: 1.0,
                        initialSpringVelocity: 0,
                        options: [.beginFromCurrentState, .allowUserInteraction],
                        animations: {
                            overviewCell.applyExpandedLayout(isExpanded: true)
                            self.collectionView.performBatchUpdates(nil)
                            overviewCell.contentView.layoutIfNeeded()
                        },
                        completion: { _ in
                            overviewCell.finishExpandedTransition(isExpanded: self.balanceChartState.isExpanded)
                        }
                    )
                } else {
                    self.refreshOverviewCell(animated: false)
                }
            }
        }
    }
    
    func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didSelectRange range: BalanceHistoryRange) {
        isScrubbingBalanceChart = false
        guard balanceChartState.selectedRange != range else {
            return
        }
        balanceChartState.selectedRange = range
        WalletBalanceHistoryRepository.shared.setSelectedRange(
            range,
            for: LoginManager.shared.account?.userID ?? ""
        )
        let isExpanded = balanceChartState.isExpanded
        dataLoadingQueue.async { [weak self] in
            guard let self else {
                return
            }
            let chartSnapshot = self.fetchBalanceChartSnapshot(
                isExpanded: isExpanded,
                selectedRange: range
            )
            DispatchQueue.main.async {
                guard self.balanceChartState.selectedRange == range else {
                    return
                }
                self.applyChartSnapshot(chartSnapshot, forRange: range)
                self.scheduleBalanceHistoryRefresh(forcePriceRefresh: false, reconfigureOverview: false)
                self.refreshOverviewCell(animated: false)
            }
        }
    }
    
    func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didSelectChartMode mode: BalanceChartMode) {
        isScrubbingBalanceChart = false
        guard balanceChartState.chartMode != mode else {
            return
        }
        balanceChartState.chartMode = mode
        AppGroupUserDefaults.Wallet.balanceChartMode = mode
        refreshOverviewCell(animated: false)
    }
    
    func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didChangeScrubbing isScrubbing: Bool) {
        isScrubbingBalanceChart = isScrubbing
        guard !isScrubbing else {
            return
        }
        if needsReloadAfterScrub {
            needsReloadAfterScrub = false
            needsOverviewRefreshAfterScrub = false
            needsPerpsTopMoversReloadAfterScrub = false
            reloadData()
        } else {
            if needsOverviewRefreshAfterScrub {
                needsOverviewRefreshAfterScrub = false
                refreshOverviewCell(animated: false)
            }
            if needsPerpsTopMoversReloadAfterScrub {
                needsPerpsTopMoversReloadAfterScrub = false
                reloadPerpsTopMovers()
            }
        }
    }
    
    func privacyWalletOverviewCellDidTapTodayInfo(_ cell: PrivacyWalletOverviewCell) {
        let alert = PopupAlertViewController.todayPnL()
        present(alert, animated: true)
    }
    
    func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didSelectTokenAction action: TokenAction) {
        privacyOverviewActionHandler?.perform(action: action)
    }
    
    func privacyWalletOverviewCellDidSelectPendingDeposits(_ cell: PrivacyWalletOverviewCell) {
        privacyOverviewActionHandler?.showPendingDeposits()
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
        let controller = MixinTokenViewController(token: token)
        navigationController?.pushViewController(controller, animated: true)
        DispatchQueue.global().async {
            TokenDAO.shared.save(assets: [token])
        }
        reporter.report(event: .assetDetail, tags: ["wallet": "main", "source": "wallet_search"])
    }
    
}
