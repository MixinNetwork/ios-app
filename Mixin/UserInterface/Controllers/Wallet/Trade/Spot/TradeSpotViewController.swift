import UIKit
import MixinClient
import OrderedCollections
import MixinFoundation

class TradeSpotViewController: UIViewController {
    
    enum Mode: String {
        case simple
        case advanced
    }
    
    enum Section: Int, Hashable, CaseIterable {
        case amountInput
        case priceInput
        case simpleModePrice
        case openOrders
        case expiry
        case recommendations
    }
    
    enum Item: Hashable {
        case amountInput
        case priceInput
        case simpleModePrice
        case noOpenOrder
        case openOrder(id: String)
        case expiry
        case recommendedMarket(coinID: String)
    }
    
    private typealias DiffableDataSource = UICollectionViewDiffableDataSource<Section, Item>
    private typealias DataSourceSnapshot = NSDiffableDataSourceSnapshot<Section, Item>
    private typealias RecommendationCategory = MarketDashboardViewController.CryptoSubCategory
    
    private enum PriceInputAccessory: Equatable {
        case available(isSellingToken: Bool)
        case unavailable
    }
    
    private static let recommendationHeaderHeight: CGFloat = 25
    private static let recommendationCategories: [RecommendationCategory] = [
        .trending, .stock, .topGainer, .topLoser,
    ]
    
    @IBOutlet weak var collectionView: UICollectionView!
    @IBOutlet weak var reviewButtonWrapperView: UIView!
    @IBOutlet weak var reviewButton: RoundedButton!
    
    let session: SignedInSession
    
    let mode: Mode
    let pricingModel: TradePricingModel
    
    var tradeViewController: TradeViewController? {
        parent as? TradeViewController
    }
    
    var sendToken: BalancedSwapToken? {
        pricingModel.sendToken
    }
    
    var sendTokenPrecision: Int {
        fatalError("Must override")
    }
    
    var receiveToken: BalancedSwapToken? {
        pricingModel.receiveToken
    }
    
    // Key is asset id
    private(set) var swappableTokens: OrderedDictionary<String, BalancedSwapToken> = [:]
    private(set) var stockTokens: [BalancedSwapToken] = []
    private(set) var quote: SwapQuote?
    
    private let wallet: Wallet
    private let tokenSource: RouteTokenSource
    private let maxOpenOrderCount = 10
    private var tokenTask: Task<Void, Never>?
    private var stockTask: Task<Void, Never>?
    
    private var arbitrarySendAssetID: String?
    private var arbitraryReceiveAssetID: String?
    private var focusOnInput: Bool
    
    private var showReviewWrapperConstraints: [NSLayoutConstraint] = []
    private var hideReviewWrapperConstraints: [NSLayoutConstraint] = []
    
    private var dataSource: DiffableDataSource!
    private var contentSizeObservation: NSKeyValueObservation?
    private var quoteRequester: SwapQuotePeriodicRequester?
    private var amountRange: SwapQuotePeriodicRequester.AmountRange?
    
    private var openOrders: OrderedDictionary<String, TradeOrderViewModel> = [:]
    private var allOpenOrdersCount: Int?
    private var openOrderRequester: PendingTradeOrderLoader?
    
    private weak var recommendationHeader: MarketHeaderView?
    private var recommendationCategory: RecommendationCategory?
    private var recommendationMarkets: [RecommendationCategory: OrderedDictionary<String, FavorableMarket>] = [:]
    
    // TradeAmountInputCell
    private(set) weak var amountInputCell: TradeAmountInputCell?
    
    private var sendViewStyle: TradeTokenSelectorStyle = .loading {
        didSet {
            amountInputCell?.updateSendView(style: sendViewStyle)
        }
    }
    
    private var receiveViewStyle: TradeTokenSelectorStyle = .loading {
        didSet {
            amountInputCell?.updateReceiveView(style: receiveViewStyle)
        }
    }
    
    // SwapPriceCell
    private weak var swapPriceCell: SwapPriceCell?
    
    private var swapPriceContent: SwapPriceCell.Content? = nil {
        didSet {
            guard let swapPriceCell else {
                return
            }
            swapPriceCell.setContent(swapPriceContent)
            if let indexPath = collectionView.indexPath(for: swapPriceCell) {
                let context = UICollectionViewLayoutInvalidationContext()
                context.invalidateItems(at: [indexPath])
                collectionView.collectionViewLayout.invalidateLayout(with: context)
            }
        }
    }
    
    private var swapPriceProgress: Double = 0
    
    // TradePriceInputCell
    private weak var priceInputCell: TradePriceInputCell?
    
    private var priceInputAccessory: PriceInputAccessory = .unavailable {
        didSet {
            guard priceInputAccessory != oldValue, let priceInputCell else {
                return
            }
            updatePriceInputAccessoryView(
                cell: priceInputCell,
                accessory: priceInputAccessory
            )
        }
    }
    
    // TradeExpirySelectorCell
    private(set) var selectedExpiry: TradeOrder.Expiry = .oneYear
    
    private var hasInput: Bool {
        if let sendAmount = pricingModel.sendAmount {
            sendAmount != 0
        } else {
            false
        }
    }
    
    private var availableRecommendationCategories: [RecommendationCategory] {
        Self.recommendationCategories.filter { recommendationMarkets[$0] != nil }
    }
    
    init(
        session: SignedInSession,
        mode: Mode,
        wallet: Wallet,
        sendAssetID: String?,
        sendAmount: Decimal?,
        receiveAssetID: String?,
        focusOnInput: Bool,
    ) {
        self.session = session
        let tokenSource: RouteTokenSource = switch wallet {
        case .privacy, .safe:
                .mixin
        case .common:
                .web3
        }
        self.mode = mode
        self.pricingModel = TradePricingModel(
            source: tokenSource,
            sendAmount: sendAmount
        )
        self.wallet = wallet
        self.tokenSource = tokenSource
        self.arbitrarySendAssetID = sendAssetID
        self.arbitraryReceiveAssetID = receiveAssetID
        self.focusOnInput = focusOnInput
        let nib = R.nib.tradeSpotView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        pricingModel.delegate = self
        
        showReviewWrapperConstraints = [
            reviewButtonWrapperView.bottomAnchor.constraint(
                equalTo: view.keyboardLayoutGuide.topAnchor
            ),
            collectionView.bottomAnchor.constraint(
                equalTo: reviewButtonWrapperView.topAnchor
            ),
        ]
        hideReviewWrapperConstraints = [
            collectionView.bottomAnchor.constraint(
                equalTo: view.bottomAnchor
            ),
            reviewButtonWrapperView.topAnchor.constraint(
                equalTo: view.bottomAnchor
            ),
        ]
        hideReviewButtonWrapperView()
        NSLayoutConstraint.activate(showReviewWrapperConstraints)
        NSLayoutConstraint.activate(hideReviewWrapperConstraints)
        
        collectionView.register(
            R.nib.tradeSectionHeaderView,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader
        )
        collectionView.register(
            TradeViewAllFooterView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: TradeViewAllFooterView.reuseIdentifier
        )
        collectionView.register(R.nib.tradeAmountInputCell)
        collectionView.register(R.nib.tradePriceInputCell)
        collectionView.register(R.nib.swapPriceCell)
        collectionView.register(R.nib.noOpenTradeOrderCell)
        collectionView.register(R.nib.tradeOrderCell)
        collectionView.register(R.nib.tradeExpirySelectorCell)
        let layout = UICollectionViewCompositionalLayout { [weak self] (sectionIndex, environment) in
            guard let self, let section = self.dataSource.sectionIdentifier(for: sectionIndex) else {
                return nil
            }
            
            switch section {
            case .amountInput:
                let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(238))
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(238))
                let group: NSCollectionLayoutGroup = .horizontal(layoutSize: groupSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                return section
            case .priceInput:
                let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1))
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(119))
                let group: NSCollectionLayoutGroup = .horizontal(layoutSize: groupSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 20, bottom: 8, trailing: 20)
                return section
            case .simpleModePrice:
                let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(45))
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group: NSCollectionLayoutGroup = .horizontal(layoutSize: itemSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                return section
            case .openOrders:
                if !self.openOrders.isEmpty {
                    let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(70))
                    let item = NSCollectionLayoutItem(layoutSize: itemSize)
                    let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(70))
                    let group: NSCollectionLayoutGroup = .horizontal(layoutSize: groupSize, subitems: [item])
                    let footerHeight: CGFloat = self.allOpenOrdersCount == nil ? 20 : 76
                    let section = NSCollectionLayoutSection(group: group)
                    section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                    section.interGroupSpacing = 20
                    section.boundarySupplementaryItems = [
                        NSCollectionLayoutBoundarySupplementaryItem(
                            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(57)),
                            elementKind: UICollectionView.elementKindSectionHeader,
                            alignment: .top
                        ),
                        NSCollectionLayoutBoundarySupplementaryItem(
                            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(footerHeight)),
                            elementKind: UICollectionView.elementKindSectionFooter,
                            alignment: .bottom
                        ),
                    ]
                    let background: NSCollectionLayoutDecorationItem = .background(
                        elementKind: SectionBackgroundView.CornerRadius.small.rawValue
                    )
                    background.contentInsets = section.contentInsets
                    section.decorationItems = [background]
                    return section
                } else {
                    let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(211))
                    let item = NSCollectionLayoutItem(layoutSize: itemSize)
                    let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(211))
                    let group: NSCollectionLayoutGroup = .horizontal(layoutSize: groupSize, subitems: [item])
                    let section = NSCollectionLayoutSection(group: group)
                    section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                    section.boundarySupplementaryItems = [
                        NSCollectionLayoutBoundarySupplementaryItem(
                            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(57)),
                            elementKind: UICollectionView.elementKindSectionHeader,
                            alignment: .top
                        )
                    ]
                    return section
                }
            case .expiry:
                let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1))
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(49))
                let group: NSCollectionLayoutGroup = .horizontal(layoutSize: groupSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                return section
            case .recommendations:
                let cardTopMargin: CGFloat = 10
                let headerTop = cardTopMargin + 20
                let headerHeight = Self.recommendationHeaderHeight
                let rowSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(50))
                let item = NSCollectionLayoutItem(layoutSize: rowSize)
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: rowSize, subitems: [item])
                let section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 20
                section.contentInsets = NSDirectionalEdgeInsets(
                    top: headerTop + headerHeight + 16,
                    leading: 20,
                    bottom: 20,
                    trailing: 20
                )
                let header = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: NSCollectionLayoutSize(
                        widthDimension: .fractionalWidth(1),
                        heightDimension: .absolute(headerHeight)
                    ),
                    elementKind: UICollectionView.elementKindSectionHeader,
                    alignment: .top,
                    absoluteOffset: CGPoint(x: 0, y: headerTop)
                )
                header.extendsBoundary = false
                section.boundarySupplementaryItems = [header]
                let background = NSCollectionLayoutDecorationItem.background(
                    elementKind: SectionBackgroundView.CornerRadius.small.rawValue
                )
                background.contentInsets = NSDirectionalEdgeInsets(
                    top: cardTopMargin,
                    leading: 20,
                    bottom: 0,
                    trailing: 20
                )
                section.decorationItems = [background]
                return section
            }
        }
        layout.register(SectionBackgroundView.self, forDecorationViewOfKind: SectionBackgroundView.CornerRadius.small.rawValue)
        collectionView.collectionViewLayout = layout
        contentSizeObservation = collectionView.observe(\.contentSize) { [weak self] (collectionView, _) in
            guard let self else {
                return
            }
            let reviewButtonFrame = self.reviewButton.convert(self.reviewButton.bounds, to: self.view)
            let contentViewFrame = collectionView.convert(collectionView.bounds, to: self.view)
            collectionView.alwaysBounceVertical = reviewButtonFrame.intersects(contentViewFrame)
        }
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        dataSource = DiffableDataSource(
            collectionView: collectionView
        ) { [weak self] (collectionView, indexPath, item) -> UICollectionViewCell? in
            self?.cell(for: collectionView, at: indexPath, item: item)
        }
        dataSource.supplementaryViewProvider = { [weak self] (collectionView, kind, indexPath) in
            self?.supplementaryView(for: collectionView, kind: kind, at: indexPath)
        }
        reloadSections()
        
        reloadTokens()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardDidShow(_:)),
            name: UIResponder.keyboardDidShowNotification,
            object: nil
        )
        switch mode {
        case .simple:
            break
        case .advanced:
            let openOrderRequester = PendingTradeOrderLoader(
                session: session,
                behavior: .watchOpeningLimitOrders(walletID: wallet.tradingWalletID(userID: session.client.userID))
            )
            openOrderRequester.delegate = self as? PendingTradeOrderLoader.Delegate
            self.openOrderRequester = openOrderRequester
            openOrderRequester.start(after: 0)
        }
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { [session] in
            guard !session.badges.hasViewed(.spotTradingManual) else {
                return
            }
            let price = try? await session.client.usdPrice(assetID: AssetID.btc)
            guard !session.badges.hasViewed(.spotTradingManual), viewIfLoaded?.window != nil, presentedViewController == nil else {
                return
            }
            session.badges.markViewed(.spotTradingManual)
            let manual = SpotTradingManualViewController(session: session, price: price ?? 62000)
            present(manual, animated: true)
        }
        switch mode {
        case .simple:
            quoteRequester?.start(delay: 0)
        case .advanced:
            openOrderRequester?.start(after: 0)
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(true)
        view.endEditing(true)
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        quoteRequester?.stop()
        openOrderRequester?.pause()
    }
    
    @IBAction func review(_ sender: RoundedButton) {
        
    }
    
    @objc func sendAmountEditingChanged(_ sender: UITextField) {
        amountRange = nil
        pricingModel.sendAmount = if let text = sender.text {
            Decimal(string: text, locale: .current)
        } else {
            nil
        }
        reloadSections()
        startQuoteRequesterIfAvailable()
    }
    
    @objc func changeSendToken(_ sender: Any) {
        
    }
    
    @objc func depositSendToken(_ sender: Any) {
        
    }
    
    @objc func inputSendTokenBalance(_ sender: Any) {
        inputSendAmount(multiplier: 1)
    }
    
    @objc func changeReceiveToken(_ sender: Any) {
        
    }
    
    @objc func togglePriceUnit(_ sender: Any) {
        pricingModel.displayPriceNumeraire.toggle()
    }
    
    @objc func priceEditingChanged(_ sender: UITextField) {
        pricingModel.displayPrice = sender.text
    }
    
    @objc private func switchToAdvancedTrade(_ sender: Any) {
        tradeViewController?.switchTo(trading: .advancedSpot)
    }
    
    @objc private func showOrders(_ sender: Any) {
        let orders = TradeOrdersViewController(
            session: session,
            wallet: wallet,
            type: nil,
            status: .pending
        )
        navigationController?.pushViewController(orders, animated: true)
    }
    
    func prepareForReuse() {
        pricingModel.prepareForReuse()
        amountInputCell?.updateSendAmountTextField(amount: nil)
        selectedExpiry = .oneYear
        reloadSections()
        reloadTokens() // Update send token balance
    }
    
    func setSendToken(_ sendToken: BalancedSwapToken?) {
        sendViewStyle = if let sendToken {
            .token(sendToken)
        } else {
            .selectable
        }
        pricingModel.sendToken = sendToken
        updatePriceInputAccessory()
        setAutoPriceUnit()
        startQuoteRequesterIfAvailable()
        saveTokenIDs()
        updateMarkets()
    }
    
    func setReceiveToken(_ receiveToken: BalancedSwapToken?) {
        receiveViewStyle = if let receiveToken {
            .token(receiveToken)
        } else {
            .selectable
        }
        pricingModel.receiveToken = receiveToken
        updatePriceInputAccessory()
        setAutoPriceUnit()
        startQuoteRequesterIfAvailable()
        saveTokenIDs()
        updateMarkets()
    }
    
    func swapSendingReceiving() {
        swap(&sendViewStyle, &receiveViewStyle)
        pricingModel.swapSendingReceiving()
        updatePriceInputAccessory()
        setAutoPriceUnit()
        startQuoteRequesterIfAvailable()
        saveTokenIDs()
        updateMarkets()
    }
    
    func balancedSwapToken(assetID: String) async throws -> BalancedSwapToken? {
        nil
    }
    
    func balancedSwapTokens(
        from swappableTokens: [SwapToken]
    ) async throws -> OrderedDictionary<String, BalancedSwapToken> {
        [:]
    }
    
    func buy(assetID receiveAssetID: String) {
        let sendAssetID = receiveAssetID == AssetID.erc20USDT
        ? AssetID.erc20USDC
        : AssetID.erc20USDT
        arbitrarySendAssetID = sendAssetID
        arbitraryReceiveAssetID = receiveAssetID
        if let receiveToken = swappableTokens[receiveAssetID] {
            setSendToken(swappableTokens[sendAssetID])
            setReceiveToken(receiveToken)
        } else {
            reloadTokens()
        }
        collectionView.setContentOffset(.zero, animated: false)
    }
    
    func reloadSections() {
        var snapshot = DataSourceSnapshot()
        
        switch mode {
        case .simple:
            snapshot.appendSections([.amountInput])
            snapshot.appendItems([.amountInput], toSection: .amountInput)
            if hasInput {
                snapshot.appendSections([.simpleModePrice])
                snapshot.appendItems([.simpleModePrice], toSection: .simpleModePrice)
            } else if let recommendationCategory, let markets = recommendationMarkets[recommendationCategory] {
                let items = markets.keys.map {
                    Item.recommendedMarket(coinID: $0)
                }
                snapshot.appendSections([.recommendations])
                snapshot.appendItems(items, toSection: .recommendations)
                let previousItems = Set(dataSource.snapshot().itemIdentifiers)
                snapshot.reconfigureItems(items.filter(previousItems.contains))
            }
        case .advanced:
            snapshot.appendSections([.amountInput, .priceInput])
            snapshot.appendItems([.amountInput], toSection: .amountInput)
            snapshot.appendItems([.priceInput], toSection: .priceInput)
            if hasInput {
                snapshot.appendSections([.expiry])
                snapshot.appendItems([.expiry], toSection: .expiry)
            } else {
                snapshot.appendSections([.openOrders])
                if openOrders.isEmpty {
                    snapshot.appendItems([.noOpenOrder], toSection: .openOrders)
                } else {
                    snapshot.appendItems(
                        openOrders.keys.map { .openOrder(id: $0) },
                        toSection: .openOrders
                    )
                }
            }
        }
        
        dataSource.apply(snapshot, animatingDifferences: false)
        updateReviewButtonVisibility(snapshot: snapshot)
    }
    
    func showMarketRecommendations() {
        guard recommendationCategory == nil else {
            return
        }
        collectionView.register(
            R.nib.marketHeaderView,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader
        )
        collectionView.register(R.nib.tradeSpotMarketCell)
        recommendationCategory = .trending
        
        for category in Self.recommendationCategories {
            reloadRecommendationMarkets(in: category)
            let requester = MarketPeriodicRequester(session: session, category: category.requestCategory)
            requester.requestOnce { [weak self] result in
                guard case .success = result else {
                    return
                }
                self?.reloadRecommendationMarkets(in: category)
            }
        }
    }
    
    func reload(openOrders: [TradeOrderViewModel]) {
        let displayOpenOrders = openOrders.prefix(maxOpenOrderCount).reduce(
            into: OrderedDictionary<String, TradeOrderViewModel>()
        ) { results, order in
            results[order.orderID] = order
        }
        self.openOrders = displayOpenOrders
        self.allOpenOrdersCount = openOrders.count > maxOpenOrderCount ? openOrders.count : nil
        var snapshot = dataSource.snapshot()
        if snapshot.sectionIdentifiers.contains(.openOrders) {
            snapshot.deleteItems(
                snapshot.itemIdentifiers(inSection: .openOrders)
            )
            if displayOpenOrders.isEmpty {
                snapshot.appendItems([.noOpenOrder], toSection: .openOrders)
            } else {
                snapshot.appendItems(
                    displayOpenOrders.keys.map { .openOrder(id: $0) },
                    toSection: .openOrders
                )
            }
            snapshot.reloadSections([.openOrders])
            dataSource.apply(snapshot, animatingDifferences: false)
        }
    }
    
    func inputSendAmount(multiplier: Decimal) {
        
    }
    
    func startQuoteRequesterIfAvailable() {
        guard mode == .simple else {
            return
        }
        pricingModel.receiveAmount = nil
        amountInputCell?.updateReceiveAmountTextField(amount: nil)
        quote = nil
        reviewButton.isEnabled = false
        quoteRequester?.stop()
        quoteRequester = nil
        guard
            let sendAmount = pricingModel.sendAmount,
            sendAmount > 0,
            let sendToken,
            let receiveToken
        else {
            swapPriceContent = nil
            reviewButton.setTitle(R.string.localizable.review(), for: .normal)
            return
        }
        if sendAmount > sendToken.decimalBalance {
            reviewButton.setTitle(R.string.localizable.insufficient_balance(), for: .normal)
        } else {
            reviewButton.setTitle(R.string.localizable.review(), for: .normal)
        }
        swapPriceContent = .calculating
        let requester = SwapQuotePeriodicRequester(
            session: session,
            sendToken: sendToken,
            sendAmount: sendAmount,
            receiveToken: receiveToken,
            slippage: 0.01,
            source: tokenSource
        )
        requester.delegate = self
        self.quoteRequester = requester
        requester.start(delay: 1)
    }
    
}

extension TradeSpotViewController {
    
    private func cell(
        for collectionView: UICollectionView,
        at indexPath: IndexPath,
        item: Item
    ) -> UICollectionViewCell {
        switch item {
        case .amountInput:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.trade_amount_input, for: indexPath)!
            if amountInputCell != cell {
                let inputAccessoryView = TradeInputAccessoryView(
                    frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 44)
                )
                inputAccessoryView.items = [
                    .init(title: "25%") { [weak self] in
                        self?.inputSendAmount(multiplier: 0.25)
                    },
                    .init(title: "50%") { [weak self] in
                        self?.inputSendAmount(multiplier: 0.5)
                    },
                    .init(title: R.string.localizable.max()) { [weak self] in
                        self?.inputSendAmount(multiplier: 1)
                    },
                ]
                inputAccessoryView.onDone = { [weak textField=cell.sendAmountTextField] in
                    textField?.resignFirstResponder()
                }
                cell.sendAmountTextField.inputAccessoryView = inputAccessoryView
                cell.sendAmountTextField.addTarget(
                    self,
                    action: #selector(sendAmountEditingChanged(_:)),
                    for: .editingChanged
                )
                cell.sendAmountTextField.delegate = self
                cell.sendTokenButton.addTarget(
                    self,
                    action: #selector(changeSendToken(_:)),
                    for: .touchUpInside
                )
                cell.depositSendTokenButton.addTarget(
                    self,
                    action: #selector(depositSendToken(_:)),
                    for: .touchUpInside
                )
                cell.sendBalanceButton.addTarget(
                    self,
                    action: #selector(inputSendTokenBalance(_:)),
                    for: .touchUpInside
                )
                cell.receiveTokenButton.addTarget(
                    self,
                    action: #selector(changeReceiveToken(_:)),
                    for: .touchUpInside
                )
                cell.swapButton.addTarget(
                    self,
                    action: #selector(swapSendingReceivingWithAnimation(_:)),
                    for: .touchUpInside
                )
                amountInputCell = cell
            }
            cell.updateSendView(style: sendViewStyle)
            cell.updateSendAmountTextField(amount: pricingModel.sendAmount)
            cell.updateReceiveAmountTextField(amount: pricingModel.receiveAmount)
            cell.updateReceiveView(style: receiveViewStyle)
            return cell
        case .priceInput:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.trade_price_input, for: indexPath)!
            cell.textField.text = pricingModel.displayPrice
            switch pricingModel.displayPriceNumeraire {
            case .send:
                cell.update(style: receiveViewStyle)
            case .receive:
                cell.update(style: sendViewStyle)
            }
            cell.load(priceRepresentation: pricingModel.priceEquation())
            if priceInputCell != cell {
                updatePriceInputAccessoryView(
                    cell: cell,
                    accessory: priceInputAccessory
                )
                cell.textField.addTarget(
                    self,
                    action: #selector(priceEditingChanged(_:)),
                    for: .editingChanged
                )
                cell.togglePriceUnitButton.addTarget(
                    self,
                    action: #selector(togglePriceUnit(_:)),
                    for: .touchUpInside
                )
                priceInputCell = cell
            }
            return cell
        case .simpleModePrice:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.swap_price, for: indexPath)!
            if swapPriceCell != cell {
                cell.footerInfoButton.addTarget(
                    self,
                    action: #selector(inputAmountByRange(_:)),
                    for: .touchUpInside
                )
                cell.togglePriceUnitButton.addTarget(
                    self,
                    action: #selector(togglePriceUnit(_:)),
                    for: .touchUpInside
                )
                cell.advancedTradingHintButton.addTarget(
                    self,
                    action: #selector(switchToAdvancedTrade(_:)),
                    for: .touchUpInside
                )
                swapPriceCell = cell
            }
            cell.setContent(swapPriceContent)
            cell.footerInfoProgressView.setProgress(swapPriceProgress, animationDuration: nil)
            return cell
        case .noOpenOrder:
            return collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.no_open_trade_order, for: indexPath)!
        case .openOrder(let id):
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.trade_order, for: indexPath)!
            if let viewModel = openOrders[id] {
                cell.load(viewModel: viewModel)
            }
            return cell
        case .expiry:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.trade_expiry_selector, for: indexPath)!
            cell.selectedExpiry = selectedExpiry
            cell.onChange = { [weak self] expiry in
                self?.selectedExpiry = expiry
            }
            return cell
        case .recommendedMarket(let coinID):
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: R.reuseIdentifier.trade_spot_market,
                for: indexPath
            )!
            if let recommendationCategory,
               let market = recommendationMarkets[recommendationCategory]?[coinID]
            {
                let raw = session.client.userDefaults.user[.cryptoMarketChangePeriodRawValue]
                cell.load(
                    market: market,
                    period: MarketChangePeriod(rawValue: raw) ?? .twentyFourHours,
                    currency: session.client.fiatCurrency,
                )
            }
            return cell
        }
    }
    
    private func supplementaryView(
        for collectionView: UICollectionView,
        kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView? {
        guard let section = dataSource.sectionIdentifier(for: indexPath.section) else {
            return nil
        }
        switch section {
        case .openOrders:
            switch kind {
            case UICollectionView.elementKindSectionHeader:
                let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: R.reuseIdentifier.trade_section_header, for: indexPath)!
                let count = allOpenOrdersCount ?? openOrders.count
                header.titleLabel.text = R.string.localizable.open_orders_count(count)
                header.disclosureImageView.isHidden = false
                header.onShowAll = { [weak self] (sender) in
                    self?.showOrders(sender)
                }
                return header
            case UICollectionView.elementKindSectionFooter:
                let view = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TradeViewAllFooterView.reuseIdentifier, for: indexPath) as! TradeViewAllFooterView
                view.viewAllButton.isHidden = allOpenOrdersCount == nil
                view.onViewAll = { [weak self] (sender) in
                    self?.showOrders(sender)
                }
                return view
            default:
                return nil
            }
        case .recommendations where kind == UICollectionView.elementKindSectionHeader:
            let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: R.reuseIdentifier.market_header,
                for: indexPath
            )!
            header.categoriesMargin = .large
            header.collectionViewHeightConstraint.constant = Self.recommendationHeaderHeight
            header.backgroundColor = .clear
            header.collectionView.backgroundColor = .clear
            header.delegate = self
            updateRecommendationHeader(header)
            recommendationHeader = header
            return header
        default:
            return nil
        }
    }
    
}

extension TradeSpotViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else {
            return false
        }
        switch item {
        case .openOrder, .recommendedMarket:
            return true
        default:
            return false
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, shouldDeselectItemAt indexPath: IndexPath) -> Bool {
        false
    }
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .openOrder(let id):
            if let viewModel = openOrders[id] {
                let viewController = TradeOrderViewController(session: session, viewModel: viewModel)
                navigationController?.pushViewController(viewController, animated: true)
            }
        case .recommendedMarket(let coinID):
            if let recommendationCategory,
               let market = recommendationMarkets[recommendationCategory]?[coinID]
            {
                let viewController = MarketViewController(session: session, market: market)
                viewController.pushingViewController = self
                navigationController?.pushViewController(viewController, animated: true)
                EventReporting.report(
                    event: .marketDetail,
                    tags: ["type": "spot", "source": "trade"]
                )
            }
        default:
            break
        }
    }
    
}

extension TradeSpotViewController: UITextFieldDelegate {
    
    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        guard textField == amountInputCell?.sendAmountTextField else {
            return true
        }
        let newText = ((textField.text ?? "") as NSString)
            .replacingCharacters(in: range, with: string)
        if newText.isEmpty {
            return true
        }
        let components = newText.components(separatedBy: Locale.current.decimalSeparator ?? ".")
        return switch components.count {
        case 1:
            true
        case 2:
            components[1].count <= sendTokenPrecision
        default:
            false
        }
    }
    
}

extension TradeSpotViewController: TradePricingModel.Delegate {
    
    func swapPricingModel(_ model: TradePricingModel, didUpdate updates: [TradePricingModel.Update]) {
        for update in updates {
            switch update {
            case .receiveAmount(let amount):
                amountInputCell?.updateReceiveAmountTextField(amount: amount)
            case .displayPrice(let text):
                priceInputCell?.textField.text = text
            case .priceToken(let token):
                if let token {
                    priceInputCell?.update(style: .token(token))
                } else {
                    priceInputCell?.update(style: .selectable)
                }
            case .priceEquation(let text):
                priceInputCell?.load(priceRepresentation: text)
                if let text {
                    swapPriceContent = .price(text)
                } else {
                    swapPriceContent = .calculating
                }
            }
        }
        switch mode {
        case .simple:
            break
        case .advanced:
            if let sendAmount = model.sendAmount, let sendToken = model.sendToken {
                if sendAmount > sendToken.decimalBalance {
                    reviewButton.setTitle(R.string.localizable.insufficient_balance(), for: .normal)
                    reviewButton.isEnabled = false
                } else {
                    reviewButton.setTitle(R.string.localizable.review(), for: .normal)
                    reviewButton.isEnabled = model.receiveAmount != nil
                }
            } else {
                reviewButton.setTitle(R.string.localizable.review(), for: .normal)
                reviewButton.isEnabled = false
            }
        }
    }
    
}

extension TradeSpotViewController: SwapQuotePeriodicRequesterDelegate {
    
    func swapQuotePeriodicRequesterWillUpdate(_ requester: SwapQuotePeriodicRequester) {
        swapPriceContent = .calculating
        reviewButton.isEnabled = false
    }
    
    func swapQuotePeriodicRequester(_ requester: SwapQuotePeriodicRequester, didUpdate result: Result<SwapQuote, any Error>) {
        switch result {
        case .success(let quote):
            self.quote = quote
            self.amountRange = nil
            session.client.logs.general.debug(category: "Trade", message: "Got quote: \(quote)")
            pricingModel.receiveAmount = quote.receiveAmount
            amountInputCell?.updateReceiveAmountTextField(
                amount: quote.receiveAmount,
            )
            swapPriceProgress = 1
            swapPriceCell?.footerInfoProgressView.setProgress(1, animationDuration: nil)
            reviewButton.isEnabled = quote.sendAmount > 0
            && quote.sendAmount <= quote.sendToken.decimalBalance
            EventReporting.report(event: .tradeSpotQuote, tags: ["type": "swap", "result": "success"])
        case .failure(let error):
            let description: String
            let amountRange: SwapQuotePeriodicRequester.AmountRange?
            let reason: String
            let advancedTradingHint: Bool
            switch error {
            case let SwapQuotePeriodicRequester.ResponseError.invalidAmount(range):
                if let sendAmount = pricingModel.sendAmount,
                   let maximum = range.maximum,
                   let symbol = sendToken?.symbol,
                   sendAmount > maximum
                {
                    let maxValue = CurrencyFormatter.localizedString(
                        from: maximum,
                        format: .precision,
                        sign: .never,
                        symbol: .custom(symbol)
                    )
                    description = R.string.localizable.error_invalid_quote_amount_detailed(maxValue)
                    advancedTradingHint = true
                } else {
                    description = R.string.localizable.error_invalid_quote_amount()
                    advancedTradingHint = false
                }
                amountRange = range
                reason = "invalid_amount"
            case BotAPIError.response(.invalidQuoteAmount):
                description = R.string.localizable.error_invalid_quote_amount()
                amountRange = nil
                reason = "invalid_amount"
                advancedTradingHint = false
            case BotAPIError.response(.noAvailableQuote):
                description = R.string.localizable.error_no_quote_detailed()
                amountRange = nil
                reason = "no_available_quote"
                advancedTradingHint = true
            case BotAPIError.response(.tokenPairNotSupported):
                description = R.string.localizable.error_trading_pair_not_supported_detailed()
                amountRange = nil
                reason = "pair_not_supported"
                advancedTradingHint = true
            case let error as BotAPIError:
                let status: Int? = switch error {
                case let .response(response):
                    response.status
                case let .unacceptableStatusCode(status):
                    status
                case let .client(.http(.response(response))):
                    response.status
                default:
                    nil
                }
                description = error.localizedDescription
                amountRange = nil
                reason = if let status, (400..<500).contains(status) {
                    "client_error"
                } else if let status, status >= 500 {
                    "server_error"
                } else {
                    "other"
                }
                advancedTradingHint = false
            default:
                description = "\(error)"
                amountRange = nil
                reason = "other"
                advancedTradingHint = false
            }
            session.client.logs.general.debug(category: "Trade", message: description)
            swapPriceContent = .error(description: description, advancedTradingHint: advancedTradingHint)
            self.amountRange = amountRange
            EventReporting.report(event: .tradeSpotQuote, tags: ["type": "swap", "result": "failure", "reason": reason])
        }
    }
    
    func swapQuotePeriodicRequester(_ requester: SwapQuotePeriodicRequester, didCountDown value: Int) {
        let progress = Double(value) / Double(requester.refreshInterval)
        session.client.logs.general.debug(category: "Trade", message: "Progress: \(progress)")
        swapPriceProgress = progress
        swapPriceCell?.footerInfoProgressView.setProgress(progress, animationDuration: 1)
    }
    
}

extension TradeSpotViewController: MarketHeaderView.Delegate {
    
    func marketHeaderView(_ view: MarketHeaderView, didSelectSubCategoryAt index: Int) {
        let categories = availableRecommendationCategories
        guard categories.indices.contains(index) else {
            return
        }
        recommendationCategory = categories[index]
        reloadSections()
    }
    
}

extension TradeSpotViewController {
    
    struct AssetIDPair {
        let send: String
        let receive: String
    }
    
    func saveTokenIDs() {
        guard
            let sendID = sendToken?.assetID,
            let receiveID = receiveToken?.assetID
        else {
            return
        }
        session.client.userDefaults.wallet[.swapTokens] = [sendID, receiveID]
    }
    
}

extension TradeSpotViewController {
    
    @objc private func swapSendingReceivingWithAnimation(_ sender: Any) {
        if let sender = sender as? UIButton, sender == amountInputCell?.swapButton {
            let animation = CABasicAnimation(keyPath: "transform.rotation")
            animation.fromValue = 0
            animation.toValue = CGFloat.pi
            animation.duration = 0.35
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            sender.layer.add(animation, forKey: nil)
        }
        swapSendingReceiving()
    }
    
    @objc private func inputAmountByRange(_ sender: Any) {
        guard let amountRange, let sendAmount = pricingModel.sendAmount else {
            return
        }
        if let minimum = amountRange.minimum, sendAmount < minimum {
            pricingModel.sendAmount = minimum
            amountInputCell?.updateSendAmountTextField(amount: minimum)
            startQuoteRequesterIfAvailable()
        } else if let maximum = amountRange.maximum, sendAmount > maximum {
            pricingModel.sendAmount = maximum
            amountInputCell?.updateSendAmountTextField(amount: maximum)
            startQuoteRequesterIfAvailable()
        }
    }
    
    @objc private func keyboardDidShow(_ notification: Notification) {
        if let textField = priceInputCell?.textField,
           textField.isFirstResponder,
           let sectionIndex = dataSource.snapshot().indexOfSection(.expiry)
        {
            let indexPath = IndexPath(item: 0, section: sectionIndex)
            collectionView.scrollToItem(at: indexPath, at: .top, animated: true)
        }
    }
    
    private func reportClientOutdated() {
        let alert = UIAlertController(
            title: R.string.localizable.update_mixin(),
            message: R.string.localizable.mixin_version_expired_description(),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: R.string.localizable.update(), style: .default, handler: { _ in
            self.navigationController?.popViewController(animated: false)
            UIApplication.shared.open(.mixinMessenger, options: [:], completionHandler: nil)
        }))
        alert.addAction(UIAlertAction(title: R.string.localizable.later(), style: .cancel, handler: { _ in
            self.navigationController?.popViewController(animated: true)
        }))
        self.present(alert, animated: true)
    }
    
    private func reloadRecommendationMarkets(in category: RecommendationCategory) {
        let databaseCategory: Market.DatabaseCategory
        let order: UserStore.Chat.RecommendationOrder
        switch category {
        case .trending:
            databaseCategory = .trending
            order = .listed
        case .stock:
            databaseCategory = .stock
            order = .listed
        case .topGainer, .topLoser:
            databaseCategory = category == .topGainer ? .topGainer : .topLoser
            let raw = session.client.userDefaults.user[.cryptoMarketChangePeriodRawValue]
            order = MarketChangePeriod(rawValue: raw) == .sevenDays
                ? .change7D(ascending: category == .topLoser)
                : .change24H(ascending: category == .topLoser)
        default:
            return
        }
        Task { [weak self, session] in
            do {
                let markets: [FavorableMarket] = try await session.client.readChat {
                    try $0.recommendedMarkets(category: databaseCategory.rawValue, order: order)
                }
                let marketsByCoinID = markets.reduce(into: OrderedDictionary<String, FavorableMarket>()) { result, market in
                    result[market.coinID] = market
                }
                guard let self else {
                    return
                }
                let wasAvailable = self.recommendationMarkets[category] != nil
                let isAvailable = !marketsByCoinID.isEmpty
                self.recommendationMarkets[category] = isAvailable ? marketsByCoinID : nil
                
                let previousCategory = self.recommendationCategory
                if let previousCategory, self.recommendationMarkets[previousCategory] == nil {
                    self.recommendationCategory = self.availableRecommendationCategories.first ?? previousCategory
                }
                if wasAvailable != isAvailable, let header = self.recommendationHeader {
                    self.updateRecommendationHeader(header)
                }
                let displayedMarketsChanged = self.recommendationCategory == category
                    || self.recommendationCategory != previousCategory
                if displayedMarketsChanged, !self.hasInput {
                    self.reloadSections()
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "TradeSpotViewController")
            }
        }
    }
    
    private func updateRecommendationHeader(_ header: MarketHeaderView) {
        let categories = availableRecommendationCategories
        header.subCategories = categories.map(\.subCategoryDisplay)
        if let recommendationCategory,
           let index = categories.firstIndex(of: recommendationCategory)
        {
            header.collectionView.selectItem(
                at: IndexPath(item: index, section: 0),
                animated: false,
                scrollPosition: .centeredHorizontally
            )
        }
    }
    
    private func updateReviewButtonVisibility(snapshot: DataSourceSnapshot) {
        let reviewButtonExclusiveSections: Set<Section> = [
            .openOrders, .recommendations
        ]
        if reviewButtonExclusiveSections.intersection(snapshot.sectionIdentifiers).isEmpty {
            showReviewButtonWrapperView()
        } else {
            hideReviewButtonWrapperView()
        }
        view.layoutSubviews()
    }
    
    private func reloadTokens() {
        tokenTask?.cancel()
        tokenTask = Task { [weak self, session, tokenSource] in
            while !Task.isCancelled, self != nil {
                do {
                    let tokens = try await session.route.spot.swappableTokens(source: tokenSource)
                    try Task.checkCancellation()
                    try await self?.reloadData(swappableTokens: tokens)
                    return
                } catch BotAPIError.response(.requiresUpdate) {
                    self?.reportClientOutdated()
                    return
                } catch {
                    guard !MixinClientError.isLifecycleInterruption(error) else {
                        return
                    }
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        }
        stockTask?.cancel()
        stockTask = Task { [weak self, session, tokenSource] in
            guard let stock = try? await session.route.spot.stockTokens(source: tokenSource),
                  let self, let tokens = try? await balancedSwapTokens(from: stock), !Task.isCancelled
            else {
                return
            }
            stockTokens = Array(tokens.values)
        }
    }
    
    private func showReviewButtonWrapperView() {
        for constraint in showReviewWrapperConstraints {
            constraint.priority = .almostRequired
        }
        for constraint in hideReviewWrapperConstraints {
            constraint.priority = .almostInexist
        }
    }
    
    private func hideReviewButtonWrapperView() {
        for constraint in showReviewWrapperConstraints {
            constraint.priority = .almostInexist
        }
        for constraint in hideReviewWrapperConstraints {
            constraint.priority = .almostRequired
        }
    }
    
    private func updatePriceInputAccessory() {
        guard let sendToken, let receiveToken else {
            priceInputAccessory = .unavailable
            return
        }
        let price = pricingModel.derivePrice(
            sendToken: sendToken,
            receiveToken: receiveToken,
            aggressive: true,
            rounding: true,
        )
        guard price != nil else {
            priceInputAccessory = .unavailable
            return
        }
        let isSellingToken = AssetID.stablecoins.contains(receiveToken.assetID)
        priceInputAccessory = .available(isSellingToken: isSellingToken)
    }
    
    private func updatePriceInputAccessoryView(
        cell: TradePriceInputCell,
        accessory: PriceInputAccessory
    ) {
        let accessoryView: TradeInputAccessoryView
        if let view = cell.textField.inputAccessoryView as? TradeInputAccessoryView {
            accessoryView = view
        } else {
            accessoryView = TradeInputAccessoryView(
                frame: CGRect(x: 0, y: 0, width: view.bounds.width, height: 44)
            )
            accessoryView.onDone = { [weak textField=cell.textField] in
                textField?.resignFirstResponder()
            }
            cell.textField.inputAccessoryView = accessoryView
        }
        switch accessory {
        case .unavailable:
            accessoryView.items = []
        case .available(let isSellingToken):
            accessoryView.items = if isSellingToken {
                [
                    .init(title: R.string.localizable.current_market_price()) { [weak self] in
                        self?.inputPrice(multiplier: 1)
                    },
                    .init(title: "+10%") { [weak self] in
                        self?.inputPrice(multiplier: 1.1)
                    },
                    .init(title: "+20%") { [weak self] in
                        self?.inputPrice(multiplier: 1.2)
                    },
                ]
            } else {
                [
                    .init(title: R.string.localizable.current_market_price()) { [weak self] in
                        self?.inputPrice(multiplier: 1)
                    },
                    .init(title: "-10%") { [weak self] in
                        self?.inputPrice(multiplier: 1 / 0.9)
                    },
                    .init(title: "-20%") { [weak self] in
                        self?.inputPrice(multiplier: 1 / 0.8)
                    },
                ]
            }
        }
    }
    
    private func reloadData(swappableTokens: [SwapToken]) async throws {
        let ids = session.client.userDefaults.wallet[.swapTokens]
        let lastTokenIDs = ids.count == 2 ? AssetIDPair(send: ids[0], receive: ids[1]) : nil
        let tokens = try await balancedSwapTokens(from: swappableTokens)
        
        let sendToken: BalancedSwapToken?
        if let id = arbitrarySendAssetID ?? lastTokenIDs?.send {
            if let token = tokens[id] {
                sendToken = token
            } else {
                sendToken = try await balancedSwapToken(assetID: id)
            }
        } else {
            sendToken = tokens.values.first { token in
                token.assetID != arbitraryReceiveAssetID
            }
        }
        
        let receiveToken: BalancedSwapToken?
        if let id = arbitraryReceiveAssetID ?? lastTokenIDs?.receive {
            if id == sendToken?.assetID {
                receiveToken = nil
            } else if let token = tokens[id] {
                receiveToken = token
            } else {
                receiveToken = try await balancedSwapToken(assetID: id)
            }
        } else {
            receiveToken = tokens.values.first { token in
                token.assetID != sendToken?.assetID
            }
        }
        
        let missingAssetID: String?
        if let id = arbitrarySendAssetID, id == arbitraryReceiveAssetID {
            missingAssetID = nil
        } else if let id = arbitrarySendAssetID, sendToken?.assetID != id {
            missingAssetID = id
        } else if let id = arbitraryReceiveAssetID, receiveToken?.assetID != id {
            missingAssetID = id
        } else {
            missingAssetID = nil
        }
        let missingAssetSymbol: String? = if let missingAssetID {
            try await session.client.tokens.fetch(assetID: missingAssetID)?.symbol
        } else {
            nil
        }
        
        try Task.checkCancellation()
        self.swappableTokens = tokens
        self.setSendToken(sendToken)
        self.setReceiveToken(receiveToken)
        if let missingAssetSymbol {
            let description = R.string.localizable.swap_not_supported(missingAssetSymbol)
            self.swapPriceContent = .error(description: description, advancedTradingHint: false)
        }
        self.updateMarkets()
        if self.focusOnInput {
            self.focusOnInput = false
            self.amountInputCell?.sendAmountTextField.becomeFirstResponder()
        }
    }
    
    private func inputPrice(multiplier: Decimal) {
        updateMarkets()
        guard let sendToken, let receiveToken else {
            return
        }
        let price = pricingModel.derivePrice(
            sendToken: sendToken,
            receiveToken: receiveToken,
            aggressive: multiplier == 1,
            rounding: false
        )
        guard let price else {
            return
        }
        pricingModel.price = TradePricingModel.rounded(
            price: price * multiplier
        )
    }
    
    private func updateMarkets() {
        var ids: [String] = []
        if let sendToken {
            ids.append(sendToken.assetID)
        }
        if let receiveToken {
            ids.append(receiveToken.assetID)
        }
        guard !ids.isEmpty else {
            return
        }
        Task { [session, ids] in
            do {
                let markets = try await session.route.markets.markets(ids: ids)
                let records = try markets.map {
                    try UserStore.MarketRecord(record: $0, coinID: $0.coinID, assetIDs: $0.assetIDs ?? [])
                }
                try await session.client.saveMarkets(records, list: .other, createdAt: Date().rfc3339String())
                NotificationCenter.default.post(
                    name: MarketDAO.didUpdateNotification,
                    object: session.client,
                    userInfo: [MarketDAO.UserInfoKey.dataSource: MarketDAO.DataSource.other],
                )
            } catch {
                session.client.logs.reportWalletError(error, category: "TradeSpotViewController")
            }
        }
    }
    
    private func setAutoPriceUnit() {
        let isSendingStablecoin = if let sendToken {
            AssetID.stablecoins.contains(sendToken.assetID)
        } else {
            false
        }
        let isReceivingStablecoin = if let receiveToken {
            AssetID.stablecoins.contains(receiveToken.assetID)
        } else {
            false
        }
        if isSendingStablecoin && !isReceivingStablecoin {
            if pricingModel.displayPriceNumeraire != .receive {
                pricingModel.displayPriceNumeraire = .receive
            }
        } else {
            if pricingModel.displayPriceNumeraire != .send {
                pricingModel.displayPriceNumeraire = .send
            }
        }
    }
    
}
