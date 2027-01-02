import UIKit
import Combine

final class PerpetualMarketSelectorViewController: UIViewController {
    
    @IBOutlet weak var searchBoxView: SearchBoxView!
    
    @IBOutlet weak var categorySelectorCollectionView: UICollectionView!
    @IBOutlet weak var categorySelectorLayout: UICollectionViewFlowLayout!
    @IBOutlet weak var categorySelectorHeightConstraint: NSLayoutConstraint!
    
    let session: SignedInSession
    
    private let wallet: Wallet
    private let intent: Intent
    private let analyticSource: String
    private let marketLoader: PerpetualMarketLoader
    private let positionsLoader: PerpetualPositionLoader
    
    private var categorySelectorController: CategorySelectorController!
    
    private var searchObserver: AnyCancellable?
    private var searchResultsKeyword: String?
    private var searchResults: [FavorablePerpetualMarket]?
    
    private var selectedCategory: DisplayCategory
    private var markets: [DisplayCategory: [FavorablePerpetualMarket]] = [:]
    private var ordering: PerpetualMarket.Ordering
    private var displayFavoritesAsRecommendations = false
    private var isUpdatingFavorites = false
    private var hasScrolledToSelectedCategory = false
    private var hasPresentedOpenPosition = false
    
    private weak var marketsCollectionView: UICollectionView!
    private weak var addToWatchlistButton: UIButton?
    
    private var trimmedKeyword: String {
        (searchBoxView.textField.text ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
    
    private var marketsForSelectedCategory: [FavorablePerpetualMarket] {
        markets[selectedCategory] ?? []
    }
    
    private var isShowingRecommendations: Bool {
        searchResults == nil
        && selectedCategory == .favorite
        && displayFavoritesAsRecommendations
    }
    
    init(
        session: SignedInSession,
        wallet: Wallet,
        category: PerpetualMarket.Category?,
        ordering: PerpetualMarket.Ordering?,
        intent: Intent,
        analyticSource: String,
    ) {
        let selectedCategory = category.map(DisplayCategory.categorized) ?? .all
        self.session = session
        self.wallet = wallet
        self.intent = intent
        self.analyticSource = analyticSource
        self.marketLoader = PerpetualMarketLoader(
            session: session,
            request: .multiple(.all),
            timeInterval: 3,
        )
        self.positionsLoader = PerpetualPositionLoader(
            session: session,
            walletID: wallet.tradingWalletID(userID: session.client.userID),
        )
        self.selectedCategory = selectedCategory
        self.ordering = ordering ?? selectedCategory.defaultOrdering
        let nib = R.nib.perpetualMarketSelectorView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    deinit {
        searchObserver?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        title = R.string.localizable.perpetual_futures()
        searchBoxView.textField.rightViewMode = .always
        searchBoxView.textField.placeholder = R.string.localizable.search_placeholder_asset()
        searchBoxView.textField.addTarget(self, action: #selector(prepareForSearch(_:)), for: .editingChanged)
        searchBoxView.textField.delegate = self
        searchObserver = NotificationCenter.default
            .publisher(for: UITextField.textDidChangeNotification, object: searchBoxView.textField)
            .debounce(for: .seconds(0.5), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else {
                    return
                }
                let keyword = self.trimmedKeyword
                guard !keyword.isEmpty, keyword != self.searchResultsKeyword else {
                    self.searchBoxView.isBusy = false
                    return
                }
                self.search(lowercasedKeyword: keyword)
            }
        
        categorySelectorController = CategorySelectorController(
            collectionView: categorySelectorCollectionView
        )
        categorySelectorCollectionView.register(R.nib.perpsMarketSelectorCategoryCell)
        categorySelectorCollectionView.dataSource = categorySelectorController
        categorySelectorCollectionView.delegate = categorySelectorController
        categorySelectorController.delegate = self
        categorySelectorCollectionView.reloadData()
        categorySelectorController.select(category: selectedCategory)
        
        let layout = UICollectionViewCompositionalLayout { [weak self] (_, _) in
            guard let self else {
                return nil
            }
            if self.isShowingRecommendations {
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .fractionalHeight(1)
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let groupSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(60)
                )
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitem: item, count: 2)
                group.interItemSpacing = .fixed(10)
                group.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20)
                let footer = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: NSCollectionLayoutSize(
                        widthDimension: .fractionalWidth(1),
                        heightDimension: .estimated(82)
                    ),
                    elementKind: UICollectionView.elementKindSectionFooter,
                    alignment: .bottom
                )
                let section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 10
                section.boundarySupplementaryItems = [footer]
                section.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 0, bottom: 0, trailing: 0)
                return section
            } else {
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(50)
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group: NSCollectionLayoutGroup = .horizontal(layoutSize: itemSize, subitems: [item])
                let header = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(42)),
                    elementKind: UICollectionView.elementKindSectionHeader,
                    alignment: .top
                )
                header.pinToVisibleBounds = true
                let section = NSCollectionLayoutSection(group: group)
                section.boundarySupplementaryItems = [header]
                section.interGroupSpacing = 20
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0)
                return section
            }
        }
        let marketsCollectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        view.addSubview(marketsCollectionView)
        marketsCollectionView.snp.makeConstraints { make in
            make.top.equalTo(categorySelectorCollectionView.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }
        self.marketsCollectionView = marketsCollectionView
        marketsCollectionView.keyboardDismissMode = .onDrag
        marketsCollectionView.backgroundColor = R.color.background()
        marketsCollectionView.register(R.nib.favorablePerpsMarketCell)
        marketsCollectionView.register(R.nib.watchlistRecommendationItemCell)
        marketsCollectionView.register(R.nib.marketLoadingCell)
        marketsCollectionView.register(
            R.nib.perpsMarketOrderingHeaderView,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader
        )
        marketsCollectionView.register(
            R.nib.watchlistRecommendationFooterView,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter
        )
        marketsCollectionView.allowsMultipleSelection = false
        marketsCollectionView.dataSource = self
        marketsCollectionView.delegate = self
        for name in [
            PerpsMarketDAO.marketsDidUpdateNotification,
            PerpsMarketDAO.favoriteNotification,
            PerpsMarketDAO.unfavoriteNotification,
        ] {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(reloadDataIfAvailable(_:)),
                name: name,
                object: nil,
            )
        }
        reloadData()
    }
    
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if !hasScrolledToSelectedCategory {
            hasScrolledToSelectedCategory = true
            categorySelectorCollectionView.layoutIfNeeded()
            categorySelectorController.scrollToSelectedCategory(animated: false)
        }
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        marketLoader.start()
        positionsLoader.start()
        session.managedTasks.submit(ReloadWatchlistRecommendationTask(category: .perps))
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        marketLoader.stop()
        positionsLoader.stop()
    }
    
    @objc private func prepareForSearch(_ textField: UITextField) {
        let keyword = self.trimmedKeyword
        if keyword.isEmpty {
            searchResultsKeyword = nil
            searchResults = nil
            marketsCollectionView.reloadData()
            marketsCollectionView.allowsMultipleSelection = isShowingRecommendations
            selectAllRecommendations()
            marketsCollectionView.checkEmpty(
                dataCount: markets.count,
                text: R.string.localizable.dont_have_assets(),
                photo: R.image.emptyIndicator.ic_hidden_assets()!
            )
            searchBoxView.isBusy = false
        } else if keyword != searchResultsKeyword {
            searchBoxView.isBusy = true
        }
    }
    
    @objc private func reloadDataIfAvailable(_ notification: Notification) {
        let available = !isShowingRecommendations // Do not mess up selection
            && !isUpdatingFavorites // Do not revert favorites
        if available {
            reloadData()
        }
    }
    
    private func reloadData() {
        assert(Thread.isMainThread)
        let ordering = self.ordering
        Task { [session, weak self] in
            do {
                let markets = try await session.perpsStore.markets.availableMarkets(
                    category: .all,
                    ordering: ordering,
                    limit: nil,
                )
                var results: [DisplayCategory: [FavorablePerpetualMarket]] = [
                    .all: markets,
                ]
                let displayFavoritesAsRecommendations: Bool
                let favorites = markets.filter(\.isFavorite)
                if favorites.isEmpty {
                    let recommendations = try await session.perpsStore.markets.watchlistRecommendations()
                    if recommendations.isEmpty {
                        results[.favorite] = []
                        displayFavoritesAsRecommendations = false
                    } else {
                        results[.favorite] = recommendations
                        displayFavoritesAsRecommendations = true
                    }
                } else {
                    results[.favorite] = favorites
                    displayFavoritesAsRecommendations = false
                }
                for market in markets {
                    guard let marketCategory = market.category.knownCase else {
                        continue
                    }
                    let displayCategory: DisplayCategory = .categorized(marketCategory)
                    if results[displayCategory] == nil {
                        results[displayCategory] = [market]
                    } else {
                        results[displayCategory]!.append(market)
                    }
                }
                guard let self, self.ordering == ordering else {
                    return
                }
                self.markets = results
                self.displayFavoritesAsRecommendations = displayFavoritesAsRecommendations
                UIView.performWithoutAnimation {
                    if let keyword = self.searchResultsKeyword {
                        self.search(lowercasedKeyword: keyword)
                    } else {
                        self.marketsCollectionView.reloadData()
                        self.marketsCollectionView.allowsMultipleSelection = self.isShowingRecommendations
                        self.marketsCollectionView.checkEmpty(
                            dataCount: self.marketsForSelectedCategory.count,
                            text: R.string.localizable.no_results(),
                            photo: R.image.emptyIndicator.ic_search_result()!
                        )
                    }
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "PerpetualMarketSelectorViewController")
            }
        }
    }
    
    private func search(lowercasedKeyword: String) {
        let searchResults = marketsForSelectedCategory.filter { market in
            let symbolMatches = market.tokenSymbol
                .lowercased()
                .contains(lowercasedKeyword)
            let tagMatches = market.tags.contains { tag in
                tag.contains(lowercasedKeyword)
            }
            return symbolMatches || tagMatches
        }
        self.searchResultsKeyword = lowercasedKeyword
        self.searchResults = searchResults
        marketsCollectionView.reloadData()
        marketsCollectionView.allowsMultipleSelection = false
        marketsCollectionView.checkEmpty(
            dataCount: searchResults.count,
            text: R.string.localizable.no_results(),
            photo: R.image.emptyIndicator.ic_search_result()!
        )
        searchBoxView.isBusy = false
    }
    
    private func market(at indexPath: IndexPath) -> FavorablePerpetualMarket {
        if let searchResults {
            searchResults[indexPath.item]
        } else {
            marketsForSelectedCategory[indexPath.item]
        }
    }
    
    private func selectAllRecommendations() {
        guard isShowingRecommendations, let favorites = markets[.favorite] else {
            return
        }
        let indexPaths = (0..<favorites.count).map { item in
            IndexPath(item: item, section: 0)
        }
        for indexPath in indexPaths {
            marketsCollectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        }
    }
    
    private func lockForFavoriteUpdate() {
        marketsCollectionView.isUserInteractionEnabled = false
        isUpdatingFavorites = true
    }
    
    private func unlockForFavoriteUpdate() {
        marketsCollectionView.isUserInteractionEnabled = true
        isUpdatingFavorites = false
    }
    
}

extension PerpetualMarketSelectorViewController: UITextFieldDelegate {
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }
    
}

extension PerpetualMarketSelectorViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        searchResults?.count ?? marketsForSelectedCategory.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let market = market(at: indexPath)
        if isShowingRecommendations {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.watchlist_recommendation_item, for: indexPath)!
            cell.loadPerps(market: market)
            return cell
        } else {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.favorable_perps_market, for: indexPath)!
            cell.reloadData(market: market)
            cell.delegate = self
            return cell
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        switch kind {
        case UICollectionView.elementKindSectionHeader:
            let header = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: R.reuseIdentifier.perps_market_ordering_header,
                for: indexPath
            )!
            header.order = ordering
            header.loopbackOrder = {
                let derivation = selectedCategory.defaultOrdering
                if header.iconButton(ordering: derivation) == nil {
                    return derivation
                } else {
                    return nil
                }
            }()
            header.delegate = self
            return header
        default:
            let footer = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: R.reuseIdentifier.watchlist_recommendation_action,
                for: indexPath
            )!
            footer.delegate = self
            self.addToWatchlistButton = footer.actionButton
            return footer
        }
    }
    
}

extension PerpetualMarketSelectorViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if isShowingRecommendations {
            addToWatchlistButton?.isEnabled = !(collectionView.indexPathsForSelectedItems?.isEmpty ?? true)
            return
        }
        collectionView.deselectItem(at: indexPath, animated: false)
        guard let navigationController, navigationController.topViewController === self else {
            return
        }
        let market = market(at: indexPath)
        Task { [session, wallet, intent, analyticSource, weak self] in
            let sideToOpen: PerpetualOrderSide?
            switch intent {
            case .openPosition(let side):
                guard let self else {
                    return
                }
                if self.hasPresentedOpenPosition {
                    sideToOpen = nil
                } else {
                    let hasPosition = (try? await session.perpsStore.positions.hasPosition(marketID: market.marketID)) ?? false
                    sideToOpen = hasPosition ? nil : side
                }
            default:
                sideToOpen = nil
            }
            guard let self,
                  let navigationController = self.navigationController,
                  navigationController.topViewController === self
            else {
                return
            }
            var viewControllers = navigationController.viewControllers
            let viewModel = PerpetualMarketViewModel(market: market)
            let marketController = PerpetualMarketViewController(
                session: session,
                wallet: wallet,
                viewModel: viewModel,
            )
            viewControllers.append(marketController)
            if let side = sideToOpen {
                let open = OpenPerpsPositionViewController(
                    session: session,
                    wallet: wallet,
                    side: side,
                    presentMarketViewOnSuccess: true,
                    viewModel: viewModel,
                    leaderPosition: nil,
                )
                viewControllers.append(open)
                self.hasPresentedOpenPosition = true
            } else {
                EventReporting.report(
                    event: .marketDetail,
                    tags: ["type": "perps", "source": analyticSource],
                )
            }
            navigationController.setViewControllers(viewControllers, animated: true)
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        addToWatchlistButton?.isEnabled = !(collectionView.indexPathsForSelectedItems?.isEmpty ?? true)
    }
    
}

extension PerpetualMarketSelectorViewController: PerpetualMarketSelectorViewController.CategorySelectorControllerDelegate {
    
    func categorySelectorController(
        _ controller: CategorySelectorController,
        didSelectCategory category: DisplayCategory
    ) {
        self.selectedCategory = category
        let newOrder = category.defaultOrdering
        if ordering != newOrder {
            ordering = newOrder
            reloadData()
        } else if let searchResultsKeyword {
            search(lowercasedKeyword: searchResultsKeyword)
        } else {
            marketsCollectionView.reloadData()
            marketsCollectionView.allowsMultipleSelection = isShowingRecommendations
            selectAllRecommendations()
            marketsCollectionView.checkEmpty(
                dataCount: marketsForSelectedCategory.count,
                text: R.string.localizable.no_results(),
                photo: R.image.emptyIndicator.ic_search_result()!
            )
        }
    }
    
}

extension PerpetualMarketSelectorViewController: PerpsMarketOrderingHeaderView.Delegate {
    
    func perpsMarketOrderingHeaderView(_ view: PerpsMarketOrderingHeaderView, didSwitchToOrdering order: PerpetualMarket.Ordering) {
        self.ordering = order
        reloadData()
    }
    
}

extension PerpetualMarketSelectorViewController: FavorablePerpsMarketCell.Delegate {
    
    func favorablePerpsMarketCellWantsToggleFavorite(_ cell: FavorablePerpsMarketCell) {
        guard let indexPath = marketsCollectionView.indexPath(for: cell) else {
            return
        }
        lockForFavoriteUpdate()
        let market = market(at: indexPath)
        if market.isFavorite {
            cell.favoriteButton.setFavorite(false, animated: true)
            Task { [weak self, session] in
                do {
                    try await session.route.perps.unfavoriteMarket(marketID: market.marketID)
                    try await session.perpsStore.markets.unfavorite(marketIDs: [market.marketID])
                    self?.unlockForFavoriteUpdate()
                    market.isFavorite = false
                    if let self,
                       self.selectedCategory != .favorite,
                       let all = self.markets[.all]
                    {
                        self.markets[.favorite] = all.filter(\.isFavorite)
                    }
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.watchlist_remove_desc(market.displaySymbol))
                } catch {
                    cell.favoriteButton.setFavorite(true, animated: false)
                    self?.unlockForFavoriteUpdate()
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
            EventReporting.report(
                event: .marketWatchlistRemove,
                tags: ["type": "perps", "source": "perps_markets_dialog"]
            )
        } else {
            cell.favoriteButton.setFavorite(true, animated: true)
            Task { [weak self, session] in
                do {
                    try await session.route.perps.favoriteMarket(marketID: market.marketID)
                    try await session.perpsStore.markets.favorite(marketIDs: [market.marketID])
                    self?.unlockForFavoriteUpdate()
                    market.isFavorite = true
                    if let self,
                       self.selectedCategory != .favorite,
                       let all = self.markets[.all]
                    {
                        self.markets[.favorite] = all.filter(\.isFavorite)
                    }
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.watchlist_add_desc(market.displaySymbol))
                } catch {
                    cell.favoriteButton.setFavorite(false, animated: false)
                    self?.unlockForFavoriteUpdate()
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
            EventReporting.report(
                event: .marketWatchlistAdd,
                tags: ["type": "perps", "source": "perps_markets_dialog"]
            )
        }
    }
    
}

extension PerpetualMarketSelectorViewController: WatchlistRecommendationFooterView.Delegate {
    
    func watchlistRecommendationFooterViewDidInvokeAction(_ footerView: WatchlistRecommendationFooterView) {
        guard
            let indexPaths = marketsCollectionView.indexPathsForSelectedItems,
            !indexPaths.isEmpty,
            let favorites = markets[.favorite]
        else {
            return
        }
        let selectedMarketIDs = indexPaths.map { indexPath in
            favorites[indexPath.item].marketID
        }
        guard !selectedMarketIDs.isEmpty else {
            return
        }
        marketsCollectionView.isUserInteractionEnabled = false
        footerView.actionButton.isBusy = true
        Task {
            defer {
                footerView.actionButton.isBusy = false
                marketsCollectionView.isUserInteractionEnabled = true
            }
            do {
                try await session.route.perps.favoriteMarkets(marketIDs: selectedMarketIDs)
                try await session.perpsStore.markets.favorite(marketIDs: selectedMarketIDs)
                reloadData()
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
        EventReporting.report(
            event: .marketWatchlistAdd,
            tags: ["type": "perps", "source": "perps_markets_dialog"]
        )
    }
    
}

extension PerpetualMarketSelectorViewController {
    
    enum Intent {
        case view
        case openPosition(side: PerpetualOrderSide)
    }
    
    enum DisplayCategory: Hashable {
        
        case all
        case favorite
        case categorized(PerpetualMarket.Category)
        
        var defaultOrdering: PerpetualMarket.Ordering {
            switch self {
            case .all:
                .init(field: .score, direction: .descending)
            case .favorite:
                .init(field: .addedAt, direction: .descending)
            case .categorized:
                .init(field: .volume, direction: .descending)
            }
        }
        
    }
    
    protocol CategorySelectorControllerDelegate: AnyObject {
        func categorySelectorController(
            _ controller: CategorySelectorController,
            didSelectCategory category: DisplayCategory
        )
    }
    
    final class CategorySelectorController: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        
        weak var delegate: CategorySelectorControllerDelegate?
        
        private let collectionView: UICollectionView
        private let categories: [DisplayCategory] = [
            .all,
            .favorite,
            .categorized(.crypto),
            .categorized(.stocks),
            .categorized(.memes),
            .categorized(.indices),
            .categorized(.commodities),
            .categorized(.forex),
        ]
        
        init(collectionView: UICollectionView) {
            self.collectionView = collectionView
            super.init()
        }
        
        func select(category: DisplayCategory) {
            guard let item = categories.firstIndex(of: category) else {
                return
            }
            let indexPath = IndexPath(item: item, section: 0)
            collectionView.selectItem(at: indexPath, animated: true, scrollPosition: [])
        }
        
        func scrollToSelectedCategory(animated: Bool) {
            guard let indexPath = collectionView.indexPathsForSelectedItems?.first else {
                return
            }
            collectionView.scrollToItem(
                at: indexPath,
                at: .centeredHorizontally,
                animated: animated
            )
        }
        
        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            categories.count
        }
        
        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.perps_market_selector_category, for: indexPath)!
            let category = categories[indexPath.item]
            cell.category = switch category {
            case .all:
                    .text(R.string.localizable.perps_category_all())
            case .favorite:
                    .favorite
            case .categorized(.crypto):
                    .text(R.string.localizable.perps_category_crypto())
            case .categorized(.stocks):
                    .text(R.string.localizable.perps_category_stocks())
            case .categorized(.indices):
                    .text(R.string.localizable.perps_category_indices())
            case .categorized(.commodities):
                    .text(R.string.localizable.perps_category_commodities())
            case .categorized(.forex):
                    .text(R.string.localizable.perps_category_forex())
            case .categorized(.memes):
                    .text(R.string.localizable.perps_category_meme())
            }
            return cell
        }
        
        func collectionView(_ collectionView: UICollectionView, shouldDeselectItemAt indexPath: IndexPath) -> Bool {
            false
        }
        
        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            let category = categories[indexPath.item]
            delegate?.categorySelectorController(self, didSelectCategory: category)
            collectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: true)
        }
        
    }
    
}
