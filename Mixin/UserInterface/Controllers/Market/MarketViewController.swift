import UIKit
import MixinClient
import MixinFoundation

final class MarketViewController: UIViewController {
    
    weak var pushingViewController: UIViewController?
    
    private weak var collectionView: UICollectionView!
    private weak var actionView: MarketActionView!
    private weak var favoriteButton: FavoriteButton!
    
    private let session: SignedInSession
    private let id: Identifier
    private let isMalicious: Bool
    private let analyticSource: UserOperationAnalytics.TradeSource = .spotMarketDetail
    
    private var market: FavorableMarket?
    private var tokens: [MixinTokenItem]?
    private var tradingToken: MixinTokenItem?
    private var viewModel: MarketViewModel
    private var isDescriptionExpanded = false
    private var chartPoints: [ChartView.Point]?
    private var chartPeriod: PriceHistoryPeriod
    private var requester: MarketPeriodicRequester?
    private var reloadLocalTask: Task<Void, Never>?
    private var reloadAlertTask: Task<Void, Never>?
    private var reloadChartTask: Task<Void, Never>?
    private var reloadTokensTask: Task<Void, Never>?
    
    private var tokenPriceChartCell: TokenPriceChartCell? {
        let indexPath = IndexPath(item: 0, section: Section.chart.rawValue)
        return collectionView.cellForItem(at: indexPath) as? TokenPriceChartCell
    }
    
    private var displayChange: TokenPriceChartCell.Change {
        guard let market else {
            return .deriveFromChart
        }
        return switch chartPeriod {
        case .day:
                .arbitrary(
                    change: market.localizedPriceChangePercentage24H,
                    color: .byValue(market.decimalPriceChangePercentage24H)
                )
        case .week:
                .arbitrary(
                    change: market.localizedPriceChangePercentage7D,
                    color: .byValue(market.decimalPriceChangePercentage7D)
                )
        default:
                .deriveFromChart
        }
    }
    
    init(session: SignedInSession, token: MixinTokenItem) {
        self.session = session
        self.id = .asset(token.assetID)
        self.isMalicious = token.isMalicious
        self.market = nil
        self.tokens = [token]
        self.viewModel = MarketViewModel(token: token, currency: session.client.fiatCurrency)
        self.chartPoints = nil
        self.chartPeriod = session.client.userDefaults.wallet[.marketChartPeriod]
            .flatMap(PriceHistoryPeriod.init(rawValue:)) ?? .day
        super.init(nibName: nil, bundle: nil)
        self.title = token.symbol
    }
    
    init(session: SignedInSession, token: Web3Token) {
        self.session = session
        self.id = .asset(token.assetID)
        self.isMalicious = token.isMalicious
        self.market = nil
        self.tokens = nil
        self.viewModel = MarketViewModel(token: token, currency: session.client.fiatCurrency)
        self.chartPoints = nil
        self.chartPeriod = session.client.userDefaults.wallet[.marketChartPeriod]
            .flatMap(PriceHistoryPeriod.init(rawValue:)) ?? .day
        super.init(nibName: nil, bundle: nil)
        self.title = token.symbol
    }
    
    init(session: SignedInSession, market: FavorableMarket) {
        self.session = session
        self.id = .coin(market.coinID)
        self.isMalicious = false
        self.market = market
        self.tokens = nil
        self.viewModel = MarketViewModel(market: market, currency: session.client.fiatCurrency)
        self.chartPoints = nil
        self.chartPeriod = session.client.userDefaults.wallet[.marketChartPeriod]
            .flatMap(PriceHistoryPeriod.init(rawValue:)) ?? .day
        super.init(nibName: nil, bundle: nil)
        self.title = market.symbol
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let favoriteButton = FavoriteButton(config: .barButton)
        favoriteButton.addTarget(
            self,
            action: #selector(toggleFavorite(_:)),
            for: .touchUpInside
        )
        navigationItem.rightBarButtonItems = [
            .tintedIcon(image: R.image.ic_share(), target: self, action: #selector(shareMarket(_:))),
            UIBarButtonItem(customView: favoriteButton),
        ]
        self.favoriteButton = favoriteButton
        
        view.backgroundColor = R.color.background_secondary()
        
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, _ in
            let section = Section(rawValue: sectionIndex)!
            let size = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1),
                heightDimension: .estimated(110),
            )
            let item = NSCollectionLayoutItem(layoutSize: size)
            let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
            let layoutSection = NSCollectionLayoutSection(group: group)
            guard let self, numberOfItems(in: section) > 0 else {
                return layoutSection
            }
            let insets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 0, trailing: 20)
            layoutSection.contentInsets = insets
            switch section {
            case .stats, .myBalance, .infos:
                let background = NSCollectionLayoutDecorationItem.background(
                    elementKind: SectionBackgroundView.CornerRadius.small.rawValue,
                )
                background.contentInsets = insets
                layoutSection.decorationItems = [background]
            case .warning, .chart, .description:
                break
            }
            if section == .infos {
                layoutSection.contentInsets.top += 10
            }
            if section == .stats || section == .infos {
                layoutSection.contentInsets.bottom += 10
            }
            return layoutSection
        }
        layout.register(
            SectionBackgroundView.self,
            forDecorationViewOfKind: SectionBackgroundView.CornerRadius.small.rawValue,
        )
        let collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.backgroundColor = R.color.background_secondary()
        collectionView.alwaysBounceVertical = true
        collectionView.register(
            MaliciousTokenWarningCell.self,
            forCellWithReuseIdentifier: ReuseIdentifier.warning,
        )
        collectionView.register(
            TokenSectionTitleCell.self,
            forCellWithReuseIdentifier: ReuseIdentifier.title,
        )
        collectionView.register(R.nib.tokenPriceChartCell)
        collectionView.register(R.nib.tokenStatsCell)
        collectionView.register(R.nib.tokenMyBalanceCell)
        collectionView.register(R.nib.tokenInfoCell)
        collectionView.register(R.nib.marketDescriptionCell)
        view.addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview()
        }
        self.collectionView = collectionView
        collectionView.dataSource = self
        collectionView.delegate = self
        
        let actionView = R.nib.marketActionView(withOwner: nil)!
        view.addSubview(actionView)
        actionView.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.top.equalTo(collectionView.snp.bottom)
            make.bottom.equalTo(view.safeAreaLayoutGuide.snp.bottom)
            make.height.equalTo(82)
        }
        self.actionView = actionView
        actionView.alertButton.addTarget(
            self,
            action: #selector(alert(_:)),
            for: .touchUpInside
        )
        actionView.tradeButton.addTarget(
            self,
            action: #selector(trade(_:)),
            for: .touchUpInside
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadAlert),
            name: MarketAlertDAO.didChangeNotification,
            object: nil
        )
        
        if chartPoints == nil {
            reloadPriceChart(period: chartPeriod)
        }
        
        if let market {
            viewModel.update(market: market, tokens: [], currency: session.client.fiatCurrency)
            collectionView.reloadData()
            favoriteButton.setFavorite(market.isFavorite, animated: false)
        }
        reloadFromLocal()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadFromLocal),
            name: MarketDAO.didUpdateNotification,
            object: nil
        )
        requester = MarketPeriodicRequester(session: session, id: id.value, onNotFound: { [weak self] in
            guard let self else {
                return
            }
            self.market = nil
            self.favoriteButton.isHidden = true
            self.viewModel.updateWithMarketNotFound()
            self.collectionView.reloadData()
            self.actionView.tradeButton.isEnabled = false
            switch id {
            case .coin(let coinID):
                Task { [client = self.session.client] in
                    try? await client.deleteMarket(coinID: coinID)
                }
            case .asset:
                break
            }
        })
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        requester?.start()
    }
    
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if view.safeAreaInsets.bottom < 1 {
            collectionView.contentInset.bottom = 10
        } else {
            collectionView.contentInset.bottom = 0
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        requester?.pause()
    }
    
    @objc private func toggleFavorite(_ sender: Any) {
        guard let market else {
            return
        }
        if market.isFavorite {
            market.isFavorite = false
            favoriteButton.setFavorite(false, animated: true)
            Task { [weak self, session] in
                do {
                    try await session.route.markets.unfavorite(coinID: market.coinID)
                    try await session.client.unfavoriteMarkets(coinIDs: [market.coinID])
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.watchlist_remove_desc(market.symbol))
                } catch {
                    if let self {
                        showAutoHiddenHud(style: .error, text: error.localizedDescription)
                        market.isFavorite = true
                        self.favoriteButton.setFavorite(true, animated: false)
                    }
                }
            }
            EventReporting.report(
                event: .marketWatchlistRemove,
                tags: ["type": "spot", "source": "market_detail"]
            )
        } else {
            market.isFavorite = true
            favoriteButton.setFavorite(true, animated: true)
            Task { [weak self, session] in
                do {
                    try await session.route.markets.favorite(coinID: market.coinID)
                    try await session.client.favoriteMarkets(coinIDs: [market.coinID])
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.watchlist_add_desc(market.symbol))
                } catch {
                    if let self {
                        showAutoHiddenHud(style: .error, text: error.localizedDescription)
                        market.isFavorite = false
                        self.favoriteButton.setFavorite(false, animated: false)
                    }
                }
            }
            EventReporting.report(
                event: .marketWatchlistAdd,
                tags: ["type": "spot", "source": "market_detail"]
            )
        }
    }
    
    @objc private func shareMarket(_ sender: Any) {
        guard let market, let chartPoints else {
            return
        }
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task { [weak self, session] in
            let code = try? await session.reward.referral().availableRebatingCode
            hud.hide()
            let share = PopupShareViewController(
                session: session,
                contentViewController: ShareMarketContentViewController(
                    client: session.client,
                    market: market,
                    points: chartPoints,
                    rebatingCode: code,
                ),
                rebatingCode: code,
            )
            self?.present(share, animated: true)
        }
    }
    
    @objc private func alert(_ sender: Any) {
        guard let market else {
            return
        }
        NotificationManager.shared.getAuthorized { isAuthorized in
            if isAuthorized {
                let coin = MarketAlertCoin(market: market)
                let alerts = AllMarketAlertsViewController(session: self.session, initialCoin: coin)
                self.navigationController?.pushViewController(alerts, animated: true)
            } else {
                self.requestEnableNotifications()
            }
        }
    }
    
    @objc private func trade(_ sender: Any) {
        if let token = tradingToken ?? tokens?.first {
            UserOperationAnalytics.tradeSource = .spotMarketDetail
            if let trade = pushingViewController as? TradeMixinSpotViewController {
                trade.buy(assetID: token.assetID)
                navigationController?.popViewController(animated: true)
            } else {
                let trade = TradeViewController(
                    session: session,
                    wallet: .privacy,
                    trading: .simpleSpot,
                    sendAssetID: AssetID.erc20USDT,
                    receiveAssetID: token.assetID,
                    referral: nil,
                )
                if let trade {
                    navigationController?.pushViewController(trade, animated: true)
                }
            }
        } else if let market {
            alert(R.string.localizable.swap_not_supported(market.symbol))
        }
    }
    
    @objc private func reloadFromLocal() {
        reloadLocalTask?.cancel()
        reloadLocalTask = Task { [weak self, client = session.client, id] in
            do {
                let market: FavorableMarket? = switch id {
                case .coin(let coinID):
                    try await client.market(coinID: coinID)
                case .asset(let assetID):
                    try await client.readChat { try $0.market(assetID: assetID) }
                }
                guard let market, !Task.isCancelled else {
                    return
                }
                let hasAlert = try await client.alertExists(coinID: market.coinID)
                guard let self, !Task.isCancelled else {
                    return
                }
                self.market = market
                self.viewModel.update(market: market, tokens: [], currency: client.fiatCurrency)
                self.collectionView.reloadData()
                self.reloadTokens(market: market)
                self.favoriteButton.setFavorite(market.isFavorite, animated: false)
                self.actionView.hasAlert = hasAlert
            } catch {
                guard !MixinClientError.isLifecycleInterruption(error) else {
                    return
                }
                client.logs.reportWalletError(error, category: "MarketView")
            }
        }
    }
    
    @objc private func reloadAlert() {
        guard let market else {
            return
        }
        reloadAlertTask?.cancel()
        reloadAlertTask = Task { [weak self, client = session.client, coinID = market.coinID] in
            do {
                let hasAlert = try await client.alertExists(coinID: coinID)
                guard let self, !Task.isCancelled else {
                    return
                }
                self.actionView.hasAlert = hasAlert
            } catch {
                guard !MixinClientError.isLifecycleInterruption(error) else {
                    return
                }
                client.logs.reportWalletError(error, category: "MarketView")
            }
        }
    }
    
    private func numberOfItems(in section: Section) -> Int {
        switch section {
        case .warning:
            isMalicious ? 1 : 0
        case .chart:
            1
        case .stats:
            viewModel.stats == nil ? 0 : StatsRow.allCases.count
        case .infos:
            viewModel.infos.count
        case .myBalance:
            viewModel.balance == nil ? 0 : MyBalanceRow.allCases.count
        case .description:
            viewModel.description == nil ? 0 : 1
        }
    }
    
    private func reloadPriceChart(period: PriceHistoryPeriod) {
        reloadChartTask?.cancel()
        reloadChartTask = Task { [id, session, weak self] in
            let client = session.client
            if let storage = try? await { () async throws -> PriceHistoryStorage? in
                switch id {
                case .coin(let id):
                    try await client.priceHistory(coinID: id, period: period)
                case .asset(let id):
                    try await client.priceHistory(assetID: id, period: period.rawValue)
                }
            }(), let points = PriceHistory(storage: storage)?.chartViewPoints() {
                guard !Task.isCancelled else {
                    return
                }
                self?.reloadPriceChart(period: period, points: points)
            }
            do {
                let price = try await session.route.markets.priceHistory(id: id.value, period: period)
                try Task.checkCancellation()
                if let storage = price.asStorage() {
                    try? await client.savePriceHistory(storage)
                }
                let points = price.chartViewPoints()
                guard !Task.isCancelled else {
                    return
                }
                self?.reloadPriceChart(period: period, points: points)
            } catch {
                return
            }
        }
    }
    
    private func reloadPriceChart(period: PriceHistoryPeriod, points: [ChartView.Point]) {
        guard period == self.chartPeriod else {
            return
        }
        self.chartPoints = points
        if let cell = tokenPriceChartCell {
            cell.updateChart(points: points)
            if let market {
                cell.updatePriceAndChangeByMarket(
                    price: market.localizedPrice(currency: session.client.fiatCurrency),
                    change: displayChange,
                    points: points
                )
            } else if let token = tokens?.first {
                cell.updatePriceAndChangeByMarket(
                    price: token.localizeFiatMoneyPrice(currency: session.client.fiatCurrency),
                    change: displayChange,
                    points: points
                )
            }
        }
    }
    
    private func reloadTokens(market: Market) {
        guard let ids = market.assetIDs, !ids.isEmpty else {
            return
        }
        reloadTokensTask?.cancel()
        reloadTokensTask = Task { [weak self, client = session.client] in
            do {
                let uniqueIDs = Set(ids)
                let tokens = try await client.tokenItems(with: uniqueIDs)
                    .filter(\.isDisplayable)
                    .sorted { one, another in
                        one.decimalBalance > another.decimalBalance
                    }
                let tradingAssetID = ids.first
                var tradingToken: MixinTokenItem?
                if let id = tradingAssetID {
                    tradingToken = tokens.first { token in
                        token.assetID == id
                    }
                }
                guard let self, !Task.isCancelled else {
                    return
                }
                self.update(market: market, tokens: tokens, tradingToken: tradingToken)
                if tokens.count != uniqueIDs.count {
                    let missingAssetIDs = uniqueIDs.subtracting(tokens.map(\.assetID))
                    client.logs.general.debug(category: "MarketView", message: "Load missing asset: \(missingAssetIDs)")
                    do {
                        let missingTokens = try await client.http.safeTokens(ids: missingAssetIDs)
                        let missingTokenItems = try await client.tokenItems(for: missingTokens.filter(\.isDisplayable))
                        let allTokens = tokens + missingTokenItems
                        if let id = tradingAssetID {
                            tradingToken = allTokens.first { token in
                                token.assetID == id
                            }
                        }
                        guard !Task.isCancelled else {
                            return
                        }
                        self.update(market: market, tokens: allTokens, tradingToken: tradingToken)
                    } catch {
                        client.logs.general.debug(category: "MarketView", message: "\(error)")
                    }
                }
            } catch {
                guard !MixinClientError.isLifecycleInterruption(error) else {
                    return
                }
                client.logs.reportWalletError(error, category: "MarketView")
            }
        }
    }
    
    private func update(
        market: Market,
        tokens: [MixinTokenItem],
        tradingToken: MixinTokenItem?,
    ) {
        self.tokens = tokens
        self.tradingToken = tradingToken
        viewModel.update(market: market, tokens: tokens, currency: session.client.fiatCurrency)
        collectionView.reloadData()
    }
    
    // `completion` is not called on failure
    private func pickSingleToken(completion: @escaping (MixinTokenItem) -> Void) {
        guard let tokens else {
            return
        }
        if tokens.count == 1 {
            completion(tokens[0])
        } else if tokens.count > 1, let name = market?.name {
            let selector = MarketTokenSelectorViewController(name: name, tokens: tokens) { index in
                completion(tokens[index])
            }
            present(selector, animated: true)
        }
    }
    
    private func requestEnableNotifications() {
        let tip = PopupTipViewController(session: session, tip: .notification)
        present(tip, animated: true)
    }
    
    private func viewPerps(market: PerpetualMarket, openOnSide side: PerpetualOrderSide) {
        Task { [weak self, session] in
            let hasPosition = (try? await session.perpsStore.positions.hasPosition(marketID: market.marketID)) ?? false
            guard let self else {
                return
            }
            let viewModel = PerpetualMarketViewModel(market: market)
            let next: UIViewController
            if hasPosition {
                next = PerpetualMarketViewController(
                    session: session,
                    wallet: .privacy,
                    viewModel: viewModel,
                )
                EventReporting.report(
                    event: .marketDetail,
                    tags: ["type": "perps", "source": "market_detail"]
                )
            } else {
                next = OpenPerpsPositionViewController(
                    session: session,
                    wallet: .privacy,
                    side: side,
                    presentMarketViewOnSuccess: true,
                    viewModel: viewModel,
                    leaderPosition: nil,
                )
                UserOperationAnalytics.tradeSource = self.analyticSource
            }
            self.navigationController?.pushViewController(next, animated: true)
        }
    }
    
}

extension MarketViewController: UICollectionViewDataSource {
    
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        Section.allCases.count
    }
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        numberOfItems(in: Section(rawValue: section)!)
    }
    
    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath,
    ) -> UICollectionViewCell {
        switch Section(rawValue: indexPath.section)! {
        case .warning:
            return collectionView.dequeueReusableCell(
                withReuseIdentifier: ReuseIdentifier.warning,
                for: indexPath,
            )
        case .chart:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: R.reuseIdentifier.token_price_chart,
                for: indexPath,
            )!
            let isPerpsAvailable: Bool
            if let market {
                isPerpsAvailable = market.perpsMarketID != nil
                cell.titleLabel.text = market.symbol
                cell.rankLabel.text = market.numberedRank
                cell.tokenIconView.setIcon(market: market)
                cell.updatePriceAndChangeByMarket(
                    price: market.localizedPrice(currency: session.client.fiatCurrency),
                    change: displayChange,
                    points: chartPoints
                )
            } else if let token = tokens?.first {
                isPerpsAvailable = false
                cell.titleLabel.text = token.symbol
                cell.rankLabel.text = nil
                cell.tokenIconView.setIcon(token: token)
                cell.updatePriceAndChangeByMarket(
                    price: token.localizeFiatMoneyPrice(currency: session.client.fiatCurrency),
                    change: displayChange,
                    points: chartPoints
                )
            } else {
                isPerpsAvailable = false
                cell.titleLabel.text = viewModel.symbol
                cell.rankLabel.text = nil
            }
            cell.rankLabel.isHidden = cell.rankLabel.text == nil
            cell.setPeriodSelection(period: chartPeriod)
            cell.updateChart(points: chartPoints)
            isPerpsAvailable ? cell.showPerpsActions() : cell.hidePerpsActions()
            cell.delegate = self
            cell.updateColors(session.client.userDefaults.user.marketColorAppearance)
            cell.chartView.delegate = self
            return cell
        case .stats:
            switch StatsRow(rawValue: indexPath.item)! {
            case .title:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: ReuseIdentifier.title,
                    for: indexPath,
                ) as! TokenSectionTitleCell
                cell.label.text = if let market {
                    market.name
                } else if let token = tokens?.first {
                    token.name
                } else {
                    nil
                }
                cell.disclosureIndicatorView.isHidden = true
                return cell
            case .marketCap:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: R.reuseIdentifier.token_stats,
                    for: indexPath,
                )!
                cell.leftTitleLabel.text = R.string.localizable.market_cap().uppercased()
                cell.setLeftContent(text: viewModel.stats?.marketCap)
                cell.rightTitleLabel.text = R.string.localizable.vol_24h().uppercased()
                cell.setRightContent(text: viewModel.stats?.fiatMoneyVolume24H)
                return cell
            case .price:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: R.reuseIdentifier.token_stats,
                    for: indexPath,
                )!
                cell.leftTitleLabel.text = R.string.localizable.high_24h().uppercased()
                cell.setLeftContent(text: viewModel.stats?.high24H)
                cell.rightTitleLabel.text = R.string.localizable.low_24h().uppercased()
                cell.setRightContent(text: viewModel.stats?.low24H)
                return cell
            }
        case .infos:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: R.reuseIdentifier.token_info,
                for: indexPath,
            )!
            let row = viewModel.infos[indexPath.item]
            cell.titleLabel.text = row.title
            cell.primaryContentLabel.text = row.primaryContent
            cell.primaryContentLabel.textColor = row.primaryContentColor
            if let content = row.secondaryContent {
                (cell.secondaryContentLabel.text, cell.secondaryContentLabel.textColor) = content
                cell.secondaryContentLabel.isHidden = false
            } else {
                cell.secondaryContentLabel.isHidden = true
            }
            return cell
        case .myBalance:
            switch MyBalanceRow(rawValue: indexPath.item)! {
            case .title:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: ReuseIdentifier.title,
                    for: indexPath,
                ) as! TokenSectionTitleCell
                cell.label.text = R.string.localizable.my_balance()
                cell.disclosureIndicatorView.isHidden = tokens?.isEmpty ?? true
                return cell
            case .content:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: R.reuseIdentifier.token_my_balance,
                    for: indexPath,
                )!
                if let balance = viewModel.balance {
                    cell.balanceLabel.text = balance.balance
                    cell.periodLabel.text = nil
                    cell.valueLabel.text = balance.value
                    cell.changeLabel.text = nil
                }
                return cell
            }
        case .description:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: R.reuseIdentifier.market_description,
                for: indexPath,
            )!
            cell.isExpanded = isDescriptionExpanded
            cell.contentLabel.text = viewModel.description
            cell.delegate = self
            return cell
        }
    }
    
}

extension MarketViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section)! {
        case .myBalance:
            pickSingleToken { token in
                let pushingToken = (self.pushingViewController as? MixinTokenViewController)?.token
                if token.assetID == pushingToken?.assetID {
                    self.navigationController?.popViewController(animated: true)
                } else {
                    let source = self.analyticSource.rawValue
                    let controller = MixinTokenViewController(
                        session: self.session,
                        token: token,
                        market: self.market,
                    )
                    self.navigationController?.pushViewController(controller, animated: true)
                    EventReporting.report(event: .assetDetail, tags: ["wallet": "main", "source": source])
                }
            }
        default:
            break
        }
    }
    
}

extension MarketViewController: ChartView.Delegate {
    
    func chartView(_ view: ChartView, extremumAnnotationForPoint point: ChartView.Point) -> String {
        let currency = session.client.fiatCurrency
        return CurrencyFormatter.localizedString(
            from: point.value * currency.decimalRate,
            format: .fiatMoneyPrice,
            sign: .never,
            symbol: .currencySymbol(currency)
        )
    }
    
    func chartView(_ view: ChartView, inspectionAnnotationForPoint point: ChartView.Point) -> String {
        switch chartPeriod {
        case .day:
            DateFormatter.shortTimeOnly.string(from: point.date)
        case .week, .month, .year, .all:
            DateFormatter.shortDateOnly.string(from: point.date)
        }
    }
    
    func chartView(_ view: ChartView, didSelectPoint point: ChartView.Point) {
        guard let base = view.points.first else {
            return
        }
        tokenPriceChartCell?.updatePriceAndChangeByChart(base: base, now: point, currency: session.client.fiatCurrency)
    }
    
    func chartViewDidCancelSelection(_ view: ChartView) {
        guard let cell = tokenPriceChartCell else {
            return
        }
        if let market {
            cell.tokenIconView.setIcon(market: market)
            cell.updatePriceAndChangeByMarket(
                price: market.localizedPrice(currency: session.client.fiatCurrency),
                change: displayChange,
                points: chartPoints
            )
        } else if let token = tokens?.first {
            cell.tokenIconView.setIcon(token: token)
            cell.updatePriceAndChangeByMarket(
                price: token.localizeFiatMoneyPrice(currency: session.client.fiatCurrency),
                change: displayChange,
                points: chartPoints
            )
        }
    }
    
}

extension MarketViewController: TokenPriceChartCell.Delegate {
    
    func tokenPriceChartCell(_ cell: TokenPriceChartCell, didSelectPeriod period: PriceHistoryPeriod) {
        chartPoints = nil
        self.chartPeriod = period
        reloadPriceChart(period: period)
        session.client.userDefaults.wallet[.marketChartPeriod] = period.rawValue
    }
    
    func tokenPriceChartCell(_ cell: TokenPriceChartCell, didSelectPerpsOn side: PerpetualOrderSide) {
        guard let marketID = market?.perpsMarketID else {
            return
        }
        Task { [weak self, session] in
            if let market = try? await session.perpsStore.markets.market(marketID: marketID) {
                self?.viewPerps(market: market, openOnSide: side)
            } else {
                let hud = Hud()
                hud.show(style: .busy, text: "")
                do {
                    let market = try await session.route.perps.market(marketID: marketID)
                    try? await session.perpsStore.markets.save(market: market)
                    hud.hide()
                    self?.viewPerps(market: market, openOnSide: side)
                } catch {
                    hud.set(style: .error, text: error.localizedDescription)
                    hud.scheduleAutoHidden()
                }
            }
        }
    }
    
}

extension MarketViewController: MarketDescriptionCell.Delegate {
    
    func marketDescriptionCellDidSelectMore(_ cell: MarketDescriptionCell) {
        guard let indexPath = collectionView.indexPath(for: cell) else {
            return
        }
        isDescriptionExpanded = true
        collectionView.reconfigureItems(at: [indexPath])
        collectionView.layoutIfNeeded()
        collectionView.scrollToItem(at: indexPath, at: .top, animated: true)
    }
    
}

extension MarketViewController {
    
    private enum Identifier {
        
        case coin(String)
        case asset(String)
        
        var value: String {
            switch self {
            case .coin(let id):
                id
            case .asset(let id):
                id
            }
        }
        
    }
    
    private enum ReuseIdentifier {
        static let warning = "warning"
        static let title = "title"
    }
    
    private enum Section: Int, CaseIterable {
        case warning
        case chart
        case stats
        case myBalance
        case infos
        case description
    }
    
    private enum MyBalanceRow: Int, CaseIterable {
        case title
        case content
    }
    
    private enum StatsRow: Int, CaseIterable {
        case title
        case marketCap
        case price
    }
    
    private final class MarketViewModel {
        
        struct Info {
            
            let title: String
            let primaryContent: String
            let primaryContentColor: UIColor
            let secondaryContent: (String, UIColor)?
            
            init(
                title: String,
                primaryContent: String,
                primaryContentColor: UIColor = R.color.text()!,
                secondaryContent: (String, UIColor)? = nil
            ) {
                self.title = title
                self.primaryContent = primaryContent
                self.primaryContentColor = primaryContentColor
                self.secondaryContent = secondaryContent
            }
            
            static func contentNotApplicable(title: String) -> Info {
                Info(
                    title: title,
                    primaryContent: .notApplicable,
                    primaryContentColor: R.color.text_tertiary()!
                )
            }
            
            static func marketInfos(market: Market, currency: FiatCurrency) -> [Info] {
                var infos: [Info] = []
                if let marketCap = Decimal(string: market.marketCap, locale: .enUSPOSIX) {
                    let title = R.string.localizable.market_cap().uppercased()
                    switch marketCap {
                    case 0:
                        infos.append(Info.contentNotApplicable(title: title))
                    default:
                        let content = NamedLargeNumberFormatter.string(
                            number: marketCap * currency.decimalRate,
                            currency: currency,
                        )
                        infos.append(Info(title: title, primaryContent: content))
                    }
                }
                if let circulatingSupply = Decimal(string: market.circulatingSupply, locale: .enUSPOSIX) {
                    let title = R.string.localizable.circulation_supply().uppercased()
                    switch circulatingSupply {
                    case 0:
                        infos.append(Info.contentNotApplicable(title: title))
                    default:
                        let content = NamedLargeNumberFormatter.string(
                            number: circulatingSupply,
                            currency: nil,
                        )
                        infos.append(Info(title: title, primaryContent: content + " " + market.symbol))
                    }
                }
                if let totalSupply = Decimal(string: market.totalSupply, locale: .enUSPOSIX) {
                    let title = R.string.localizable.total_supply().uppercased()
                    switch totalSupply {
                    case 0:
                        infos.append(Info.contentNotApplicable(title: title))
                    default:
                        let content = NamedLargeNumberFormatter.string(
                            number: totalSupply,
                            currency: nil,
                        )
                        infos.append(Info(title: title, primaryContent: content + " " + market.symbol))
                    }
                }
                if let ath = Decimal(string: market.ath, locale: .enUSPOSIX) {
                    let title = R.string.localizable.all_time_high().uppercased()
                    switch ath {
                    case 0:
                        infos.append(Info.contentNotApplicable(title: title))
                    default:
                        let price = CurrencyFormatter.localizedString(
                            from: ath * currency.decimalRate,
                            format: .fiatMoneyPrice,
                            sign: .never,
                            symbol: .currencySymbol(currency)
                        )
                        let date = (
                            DateFormatter.shortDateOnly.string(fromRFC3339: market.athDate) ?? "",
                            R.color.text_tertiary()!
                        )
                        infos.append(Info(title: title, primaryContent: price, secondaryContent: date))
                    }
                }
                if let atl = Decimal(string: market.atl, locale: .enUSPOSIX) {
                    let title = R.string.localizable.all_time_low().uppercased()
                    switch atl {
                    case 0:
                        infos.append(Info.contentNotApplicable(title: title))
                    default:
                        let price = CurrencyFormatter.localizedString(
                            from: atl * currency.decimalRate,
                            format: .fiatMoneyPrice,
                            sign: .never,
                            symbol: .currencySymbol(currency)
                        )
                        let date = (
                            DateFormatter.shortDateOnly.string(fromRFC3339: market.atlDate) ?? "",
                            R.color.text_tertiary()!
                        )
                        infos.append(Info(title: title, primaryContent: price, secondaryContent: date))
                    }
                }
                return infos
            }
            
        }
        
        struct Balance {
            
            enum Color {
                case market(MarketColor)
                case arbitrary(UIColor)
            }
            
            let balance: String
            let value: String
            
            init(balance: String, value: String) {
                self.balance = balance
                self.value = value
            }
            
        }
        
        let symbol: String
        
        private(set) var stats: MarketStatistics?
        private(set) var balance: Balance?
        private(set) var infos: [Info]
        private(set) var description: String?
        
        private var basicInfos: [Info]
        private var marketInfos: [Info]
        
        init(market: Market, currency: FiatCurrency) {
            let basicInfos = [
                Info(title: R.string.localizable.name().uppercased(), primaryContent: market.name),
                Info(title: R.string.localizable.symbol().uppercased(), primaryContent: market.symbol),
            ]
            let marketInfos = Info.marketInfos(market: market, currency: currency)
            
            self.stats = MarketStatistics(market: market, currency: currency)
            self.balance = nil
            self.infos = basicInfos + marketInfos
            
            self.symbol = market.symbol
            
            self.basicInfos = basicInfos
            self.marketInfos = marketInfos
            self.description = market.localizedDescription
        }
        
        init(token: any ValuableToken, currency: FiatCurrency) {
            let basicInfos = [
                Info(title: R.string.localizable.name().uppercased(), primaryContent: token.name),
                Info(title: R.string.localizable.symbol().uppercased(), primaryContent: token.symbol),
            ]
            let marketInfos: [Info] = []
            
            self.stats = nil
            self.balance = Balance(
                balance: token.localizedBalanceWithSymbol,
                value: token.estimateFiatMoneyBalance(currency: currency),
            )
            self.infos = basicInfos
            
            self.symbol = token.symbol
            
            self.basicInfos = basicInfos
            self.marketInfos = marketInfos
            self.description = nil
        }
        
        func updateWithMarketNotFound() {
            self.stats = nil
            self.marketInfos = [
                Info.contentNotApplicable(title: R.string.localizable.market_cap().uppercased()),
                Info.contentNotApplicable(title: R.string.localizable.circulation_supply().uppercased()),
                Info.contentNotApplicable(title: R.string.localizable.total_supply().uppercased()),
                Info.contentNotApplicable(title: R.string.localizable.all_time_high().uppercased()),
                Info.contentNotApplicable(title: R.string.localizable.all_time_low().uppercased()),
            ]
            self.infos = basicInfos + marketInfos
        }
        
        func update(market: Market, tokens: [MixinTokenItem], currency: FiatCurrency) {
            self.stats = MarketStatistics(market: market, currency: currency)
            
            self.balance = {
                let balance: Decimal
                if tokens.count == 1 {
                    balance = tokens[0].decimalBalance
                } else if tokens.count > 1 {
                    balance = tokens.reduce(0) { result, item in
                        result + item.decimalBalance
                    }
                } else {
                    balance = 0
                }
                
                return Balance(
                    balance: CurrencyFormatter.localizedString(
                        from: balance,
                        format: .precision,
                        sign: .never,
                        symbol: .custom(symbol)
                    ),
                    value: "≈ " + CurrencyFormatter.localizedString(
                        from: balance * market.decimalPrice * currency.decimalRate,
                        format: .fiatMoneyPrecision,
                        sign: .never,
                        symbol: .currencySymbol(currency)
                    ),
                )
            }()
            
            self.marketInfos = Info.marketInfos(market: market, currency: currency)
            self.infos = basicInfos + marketInfos
            self.description = market.localizedDescription
        }
        
    }
    
    private final class MarketPeriodicRequester {
        
        private let session: SignedInSession
        private let id: String
        private let refreshInterval: TimeInterval = 30
        private let onNotFound: () -> Void
        
        private var isRunning = false
        private var lastReloadingDate: Date = .distantPast
        private var requestTask: Task<Void, Never>?
        
        private weak var timer: Timer?
        
        init(session: SignedInSession, id: String, onNotFound: @escaping () -> Void) {
            self.session = session
            self.id = id
            self.onNotFound = onNotFound
        }
        
        func start() {
            assert(Thread.isMainThread)
            guard !isRunning else {
                return
            }
            isRunning = true
            let delay = lastReloadingDate.addingTimeInterval(refreshInterval).timeIntervalSinceNow
            if delay <= 0 {
                session.client.logs.general.debug(category: "MarketRequester", message: "Load now")
                requestData()
            } else {
                session.client.logs.general.debug(category: "MarketRequester", message: "Load after \(delay)s")
                timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                    self?.requestData()
                }
            }
        }
        
        func pause() {
            assert(Thread.isMainThread)
            session.client.logs.general.debug(category: "MarketRequester", message: "Pause loading")
            isRunning = false
            timer?.invalidate()
            requestTask?.cancel()
            requestTask = nil
        }
        
        private func requestData() {
            assert(Thread.isMainThread)
            timer?.invalidate()
            requestTask?.cancel()
            session.client.logs.general.debug(category: "MarketRequester", message: "Request data")
            requestTask = Task { @MainActor [weak self, session, id, refreshInterval, onNotFound] in
                do {
                    let market = try await session.route.markets.market(id: id)
                    let record = try UserStore.MarketRecord(
                        record: market,
                        coinID: market.coinID,
                        assetIDs: market.assetIDs ?? [],
                    )
                    try Task.checkCancellation()
                    try await session.client.saveMarkets([record], list: .other, createdAt: Date().rfc3339String())
                    NotificationCenter.default.post(
                        name: MarketDAO.didUpdateNotification,
                        object: nil,
                        userInfo: [MarketDAO.UserInfoKey.coinID: market.coinID],
                    )
                    session.client.logs.general.debug(category: "MarketRequester", message: "Saved")
                    guard let self, self.isRunning, !Task.isCancelled else {
                        return
                    }
                    session.client.logs.general.debug(category: "MarketRequester", message: "Reload after \(refreshInterval)s")
                    self.lastReloadingDate = Date()
                    self.timer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: false) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            self?.requestData()
                        }
                    }
                } catch is CancellationError {
                    return
                } catch BotAPIError.response(.notFound) {
                    guard !Task.isCancelled else {
                        return
                    }
                    onNotFound()
                } catch {
                    session.client.logs.general.debug(category: "MarketRequester", message: "\(error)")
                    guard let self, self.isRunning, !Task.isCancelled else {
                        return
                    }
                    self.timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            self?.requestData()
                        }
                    }
                }
            }
        }
        
    }
    
}
