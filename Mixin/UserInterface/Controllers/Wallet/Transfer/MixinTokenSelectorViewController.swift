import UIKit
import MixinClient
import OrderedCollections

final class MixinTokenSelectorViewController: ChainCategorizedTokenSelectorViewController<MixinTokenItem> {
    
    let session: SignedInSession
    
    var onSelected: ((MixinTokenItem, PickUpLocation) -> Void)?
    
    private let intent: TokenSelectorIntent
    private let displayZeroBalanceItems: Bool
    
    private var searchRequest: Task<Void, Never>?
    
    init(session: SignedInSession, intent: TokenSelectorIntent) {
        self.session = session
        self.intent = intent
        self.displayZeroBalanceItems = switch intent {
        case .send:
            false
        case .receive:
            true
        }
        super.init(
            defaultTokens: [],
            defaultGroups: [],
            searchDebounceInterval: 0.5,
            selectedID: nil
        )
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        searchRequest?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        Task { [session, displayZeroBalanceItems] in
            do {
                let recentAssetIDs: [String] = try await session.client.properties.jsonObject(forKey: .transferRecentAssetIDs) ?? []
                let recentTokens = try await session.client.tokenItems(with: recentAssetIDs)
                    .filter(\.isDisplayable)
                    .reduce(into: [:]) { results, item in
                        results[item.assetID] = item
                    }
                let orderedRecentTokens = recentAssetIDs.compactMap { id in
                    recentTokens[id]
                }
                let recentTokenChanges: [String: TokenChange] = try await session.client.priceChanges(assetIDs: recentAssetIDs)
                    .compactMapValues(TokenChange.init(change:))
                let tokens = try await session.client.tokenItems(
                    hidden: false,
                    includesZeroBalanceItems: displayZeroBalanceItems,
                    limit: nil
                )
                let chainIDs = Set(tokens.compactMap(\.chainID))
                let groups = Group.mixinChains(ids: chainIDs)
                self.recentTokens = orderedRecentTokens
                self.recentTokenChanges = recentTokenChanges
                self.defaultTokens = tokens
                self.defaultGroups = groups
                self.collectionView.reloadData()
                self.reloadGroupSelection()
                self.collectionView.checkEmpty(
                    dataCount: tokens.count,
                    text: R.string.localizable.dont_have_assets(),
                    photo: R.image.emptyIndicator.ic_hidden_assets()!
                )
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokenSelectorViewController")
            }
        }
    }
    
    override func saveRecentsToStorage(tokens: any Sequence<MixinTokenItem>) {
        let ids = tokens.map(\.assetID)
        Task {
            do {
                try await session.client.properties.set(jsonObject: ids, forKey: .transferRecentAssetIDs)
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokenSelectorViewController")
            }
        }
    }
    
    override func clearRecentsStorage() {
        Task {
            do {
                try await session.client.properties.delete(key: .transferRecentAssetIDs)
            } catch {
                session.client.logs.reportWalletError(error, category: "MixinTokenSelectorViewController")
            }
        }
    }
    
    override func prepareForSearch(_ textField: UITextField) {
        searchRequest?.cancel()
        super.prepareForSearch(textField)
    }
    
    override func search(keyword: String) {
        searchRequest?.cancel()
        searchRequest = Task { [weak self, session, intent, displayZeroBalanceItems] in
            do {
                guard !Task.isCancelled else {
                    return
                }
                let comparator = TokenComparator<MixinTokenItem>(keyword: keyword)
                let localResults = try await session.client
                    .searchTokens(
                        keyword: keyword,
                        includesZeroBalanceItems: displayZeroBalanceItems,
                        sorting: false,
                        limit: nil
                    )
                    .sorted(using: comparator)
                let chainIDs = Set(localResults.compactMap(\.chainID))
                let localResultGroups = Group.mixinChains(ids: chainIDs)
                
                guard !Task.isCancelled else {
                    return
                }
                guard let self, self.trimmedKeyword == keyword else {
                    return
                }
                self.searchResultsKeyword = keyword
                self.searchResults = localResults
                self.searchResultGroups = localResultGroups
                if let group = self.selectedGroup, localResultGroups.contains(group) {
                    self.tokensForSelectedGroup = self.tokens(from: localResults, filteredBy: group)
                } else {
                    self.selectedGroup = nil
                    self.tokensForSelectedGroup = nil
                }
                self.collectionView.reloadData()
                self.reloadGroupSelection()
                self.reloadTokenSelection()
                
                guard intent == .receive else {
                    // Search from remote only when receiving
                    // Sending requires non-zero balance, which must be included in `localResults`
                    self.collectionView.checkEmpty(
                        dataCount: localResults.count,
                        text: R.string.localizable.no_results(),
                        photo: R.image.emptyIndicator.ic_search_result()!
                    )
                    self.searchBoxView.isBusy = false
                    return
                }
                let results = try await session.client.http.searchWalletTokens(keyword: keyword)
                let remoteResults = try await session.client.tokenItems(for: results)
                try Task.checkCancellation()
                try await self.reloadSearchResults(
                    keyword: keyword,
                    localResults: localResults,
                    remoteResults: remoteResults,
                    comparator: comparator,
                )
            } catch {
                guard !Task.isCancelled, let self, self.trimmedKeyword == keyword else {
                    return
                }
                session.client.logs.reportWalletError(error, category: "MixinTokenSelectorViewController")
                self.searchBoxView.isBusy = false
            }
        }
    }
    
    override func tokens(from allTokens: [MixinTokenItem], filteredBy group: Group) -> [MixinTokenItem] {
        switch group {
        case .byCategory:
            allTokens // Category grouping only works for SwapTokens
        case .byChain(let chain):
            allTokens.filter { (token) in
                token.chainID == chain.id
            }
        }
    }
    
    override func configureRecentCell(_ cell: ExploreRecentSearchCell, withToken token: MixinTokenItem) {
        cell.setBadgeIcon { iconView in
            iconView.setIcon(token: token)
        }
        cell.titleLabel.text = token.symbol
        if let change = recentTokenChanges[token.assetID] {
            cell.subtitleLabel.marketColor = change.value >= 0 ? .rising : .falling
            cell.subtitleLabel.text = change.description
        } else {
            cell.subtitleLabel.textColor = R.color.text_tertiary()
            cell.subtitleLabel.text = token.name
        }
    }
    
    override func configureTokenCell(_ cell: TradeTokenCell, withToken token: MixinTokenItem) {
        cell.iconView.setIcon(token: token)
        cell.maliciousWarningImageView.isHidden = true
        cell.titleLabel.text = token.name
        cell.subtitleLabel.text = token.localizedBalanceWithSymbol
        if let tag = token.chainTag {
            cell.chainLabel.text = tag
            cell.chainLabel.isHidden = false
        } else {
            cell.chainLabel.isHidden = true
        }
    }
    
    override func pickUp(token: MixinTokenItem, from location: PickUpLocation) {
        super.pickUp(token: token, from: location)
        presentingViewController?.dismiss(animated: true) { [onSelected] in
            onSelected?(token, location)
        }
    }
    
    private func reloadSearchResults(
        keyword: String,
        localResults: [MixinTokenItem],
        remoteResults: [MixinTokenItem],
        comparator: TokenComparator<MixinTokenItem>,
    ) async throws {
        try Task.checkCancellation()
        let mixedSearchResults: (items: [MixinTokenItem], groups: OrderedSet<Group>)?
        if remoteResults.isEmpty {
            mixedSearchResults = nil
        } else {
            var allItems = remoteResults.reduce(into: [String: MixinTokenItem]()) { result, token in
                result[token.assetID] = token
            }
            for item in localResults where allItems[item.assetID] == nil {
                allItems[item.assetID] = item
            }
            let sortedAllItems = allItems.values.sorted(using: comparator)
            let chainIDs = Set(sortedAllItems.map(\.chainID))
            let groups = Group.mixinChains(ids: chainIDs)
            mixedSearchResults = (sortedAllItems, groups)
        }
        guard self.trimmedKeyword == keyword else {
            return
        }
        if let mixedSearchResults {
            self.searchResultsKeyword = keyword
            self.searchResults = mixedSearchResults.items
            self.searchResultGroups = mixedSearchResults.groups
            if let group = self.selectedGroup, mixedSearchResults.groups.contains(group) {
                self.tokensForSelectedGroup = self.tokens(from: mixedSearchResults.items, filteredBy: group)
            } else {
                self.selectedGroup = nil
                self.tokensForSelectedGroup = nil
            }
            self.collectionView.reloadData()
            self.reloadGroupSelection()
            self.reloadTokenSelection()
        }
        self.collectionView.checkEmpty(
            dataCount: self.searchResults?.count ?? 0,
            text: R.string.localizable.no_results(),
            photo: R.image.emptyIndicator.ic_search_result()!
        )
        self.searchBoxView.isBusy = false
    }
    
}
