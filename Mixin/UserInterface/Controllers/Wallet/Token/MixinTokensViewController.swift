import UIKit
import MixinServices

final class MixinTokensViewController: TokensViewController {
    
    private let dataLoadingQueue = DispatchQueue(label: "one.mixin.messenger.MixinTokens")
    
    private var overview: WalletOverview?
    private var overviewTray: WalletOverview.Tray?
    private var tokens: [MixinTokenItem]?
    private var earningAvailableAssetIDs: Set<String> = []
    
    private var overviewActionHandler: PrivacyWalletOverviewActionHandler?
    private var pendingDepositObserver: PrivacyWalletPendingDepositObserver?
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
        showsCategoryBreakdown: false,
    )
    private var isScrubbingBalanceChart = false
    private var needsReloadAfterScrub = false
    private var needsOverviewRefreshAfterScrub = false
    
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
        collectionView.register(
            PrivacyWalletOverviewCell.self,
            forCellWithReuseIdentifier: PrivacyWalletOverviewCell.reuseIdentifier
        )
        collectionView.dataSource = self
        collectionView.delegate = self
        
        overviewActionHandler = PrivacyWalletOverviewActionHandler(
            tradeSource: .tokenList,
            responder: self
        )
        let pendingDepositObserver = PrivacyWalletPendingDepositObserver(delegationQueue: .main)
        pendingDepositObserver.delegate = self
        pendingDepositObserver.reloadPendingDeposits()
        self.pendingDepositObserver = pendingDepositObserver
        
        let notificationCenter: NotificationCenter = .default
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: TokenDAO.tokensDidChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: ChainDAO.chainsDidChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: TokenExtraDAO.tokenVisibilityDidChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: UTXOService.balanceDidUpdateNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(handleBalanceHistoryDidUpdate(_:)),
            name: SyncPrivacyBalanceHistoryJob.didUpdateNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(handleBalancePriceSyncDidFinish(_:)),
            name: SyncPrivacyBalancePriceHistoryJob.didFinishNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(reloadData),
            name: Currency.currentCurrencyDidChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(handleMarketColorDidChange),
            name: AppGroupUserDefaults.User.marketColorAppearanceDidChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(handleApplicationDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        reloadData()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !syncSharedBalanceChartSelection() {
            scheduleBalanceHistoryRefresh(forcePriceRefresh: false, reconfigureOverview: true)
        }
        pendingDepositObserver?.reloadPendingDeposits()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isScrubbingBalanceChart = false
        needsReloadAfterScrub = false
        needsOverviewRefreshAfterScrub = false
    }
    
    @objc private func reloadData() {
        if isScrubbingBalanceChart {
            needsReloadAfterScrub = true
            return
        }
        let isExpanded = AppGroupUserDefaults.Wallet.isBalanceChartExpanded
        let selectedRange = balanceChartState.selectedRange
        dataLoadingQueue.async { [weak self] in
            let chartSnapshot = self?.fetchBalanceChartSnapshot(
                isExpanded: isExpanded,
                selectedRange: selectedRange
            )
            let tokensValue = TokenDAO.shared.usdBalanceSum(includesHiddenTokens: false)
            let btcPrice = TokenDAO.shared.usdPrice(assetID: AssetID.btc)
            let overview = WalletOverview(
                tokensValue: tokensValue,
                perpsValue: 0,
                cashValue: 0,
                earnValue: 0,
                btcPrice: btcPrice
            )
            let tokens = TokenDAO.shared.notHiddenTokens(
                includesZeroBalanceItems: true,
                limit: nil
            )
            let products = PropertiesDAO.shared.jsonObject(
                forKey: .earnProducts,
                type: [EarnProduct].self
            ) ?? []
            let earningAvailableAssetIDs = Set(products.map(\.assetID))
            var sections: [Section] = [.overview]
            if tokens.isEmpty {
                sections.append(.emptyIndicator)
            } else {
                sections.append(.tokens)
            }
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                if self.isScrubbingBalanceChart {
                    self.needsReloadAfterScrub = true
                    return
                }
                self.sections = sections
                self.overview = overview
                if let chartSnapshot {
                    self.applyChartSnapshot(chartSnapshot, forRange: selectedRange)
                }
                self.tokens = tokens
                self.earningAvailableAssetIDs = earningAvailableAssetIDs
                self.collectionView.reloadData()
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
    
    @objc private func presentSearch(_ sender: Any) {
        let modelController = PrivacyWalletSearchModelController()
        modelController.delegate = self
        let search = WalletSearchViewController(modelController: modelController)
        navigationController?.pushViewController(search, animated: true)
    }
    
    @objc private func presentMoreMenu(_ sender: Any) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.all_transactions(), style: .default, handler: { (_) in
            let history = MixinTransactionHistoryViewController(type: nil)
            self.navigationController?.pushViewController(history, animated: true)
            reporter.report(event: .allTransactions, tags: ["source": "token_list"])
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.hidden_assets(), style: .default, handler: { (_) in
            self.navigationController?.pushViewController(HiddenMixinTokensViewController(), animated: true)
        }))
        if #available(iOS 26.0, *), let source = sender as? UIBarButtonItem {
            sheet.popoverPresentationController?.sourceItem = source
        } else {
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        }
        present(sheet, animated: true, completion: nil)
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
    
    private func overviewCell() -> PrivacyWalletOverviewCell? {
        guard let sectionIndex = sections.firstIndex(of: .overview) else {
            return nil
        }
        let indexPath = IndexPath(item: 0, section: sectionIndex)
        return collectionView.cellForItem(at: indexPath) as? PrivacyWalletOverviewCell
    }
    
    private func refreshOverviewCell(animated: Bool) {
        if isScrubbingBalanceChart {
            needsOverviewRefreshAfterScrub = true
            return
        }
        guard let sectionIndex = sections.firstIndex(of: .overview) else {
            return
        }
        if let cell = overviewCell() {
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
            collectionView.reloadSections(IndexSet(integer: sectionIndex))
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
        case .tokens:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.token, for: indexPath)!
            if let token = tokens?[indexPath.item] {
                let availableForEarning = earningAvailableAssetIDs.contains(token.assetID)
                cell.load(token: token, availableForEarning: availableForEarning)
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
            let viewController = MixinTokenViewController(token: token)
            navigationController?.pushViewController(viewController, animated: true)
            reporter.report(event: .assetDetail, tags: ["wallet": "main", "source": "token_list"])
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
        refreshOverviewCell(animated: false)
    }
    
}

extension MixinTokensViewController: PrivacyWalletOverviewCell.Delegate {
    
    func privacyWalletOverviewCellDidToggleExpanded(_ cell: PrivacyWalletOverviewCell) {
        isScrubbingBalanceChart = false
        if balanceChartState.isExpanded {
            balanceChartState.isExpanded = false
            balanceChartState.isChartLoading = false
            AppGroupUserDefaults.Wallet.isBalanceChartExpanded = false
            if let overviewCell = overviewCell() {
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
                if let overviewCell = self.overviewCell() {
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
            reloadData()
        } else if needsOverviewRefreshAfterScrub {
            needsOverviewRefreshAfterScrub = false
            refreshOverviewCell(animated: false)
        }
    }
    
    func privacyWalletOverviewCellDidTapTodayInfo(_ cell: PrivacyWalletOverviewCell) {
        let alert = PopupAlertViewController.todayPnL()
        present(alert, animated: true)
    }
    
    func privacyWalletOverviewCell(_ cell: PrivacyWalletOverviewCell, didSelectTokenAction action: TokenAction) {
        overviewActionHandler?.perform(action: action)
    }
    
    func privacyWalletOverviewCellDidSelectPendingDeposits(_ cell: PrivacyWalletOverviewCell) {
        overviewActionHandler?.showPendingDeposits()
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
        let controller = MixinTokenViewController(token: token)
        navigationController?.pushViewController(controller, animated: true)
        DispatchQueue.global().async {
            TokenDAO.shared.save(assets: [token])
        }
        reporter.report(event: .assetDetail, tags: ["wallet": "main", "source": "wallet_search"])
    }
    
}
