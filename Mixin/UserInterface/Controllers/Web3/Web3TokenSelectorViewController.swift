import UIKit
import MixinClient
import OrderedCollections

final class Web3TokenSelectorViewController: ChainCategorizedTokenSelectorViewController<Web3TokenItem> {
    
    let session: SignedInSession
    
    var onSelected: ((Web3TokenItem) -> Void)?
    
    private let wallet: Web3Wallet
    private let supportedChainIDs: Set<String>
    private let intent: TokenSelectorIntent
    private let displayZeroBalanceItems: Bool
    
    private var searchRequest: Task<Void, Never>?
    
    init(
        session: SignedInSession,
        wallet: Web3Wallet,
        supportedChainIDs: Set<String>,
        intent: TokenSelectorIntent,
    ) {
        self.session = session
        self.wallet = wallet
        self.supportedChainIDs = supportedChainIDs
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
        operationQueue.cancelAllOperations()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        let walletID = wallet.walletID
        Task {
            do {
                let tokens = try await session.web3Store.tokens.notHiddenTokens(
                    walletID: walletID,
                    includesZeroBalanceItems: displayZeroBalanceItems,
                    limit: nil,
                )
                let chainIDs = Set(tokens.compactMap(\.chainID))
                let groups = Group.web3Chains(ids: chainIDs)
                let tokensMap = tokens.reduce(into: [:]) { results, token in
                    results[token.assetID] = token
                }
                let recentAssetIDs: [String] = try await session.client.properties.jsonObject(forKey: .transferRecentAssetIDs) ?? []
                let recentTokens = recentAssetIDs.compactMap { id in
                    tokensMap[id]
                }
                self.recentTokens = recentTokens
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
                session.client.logs.reportWalletError(error, category: "Web3TokenSelector")
            }
        }
    }
    
    override func saveRecentsToStorage(tokens: any Sequence<Web3TokenItem>) {
        let ids = tokens.map(\.assetID)
        Task { [session] in
            do {
                try await session.client.properties.set(jsonObject: ids, forKey: .transferRecentAssetIDs)
            } catch {
                session.client.logs.reportWalletError(error, category: "Web3TokenSelector")
            }
        }
    }
    
    override func clearRecentsStorage() {
        Task { [session] in
            do {
                try await session.client.properties.delete(key: .transferRecentAssetIDs)
            } catch {
                session.client.logs.reportWalletError(error, category: "Web3TokenSelector")
            }
        }
    }
    
    override func prepareForSearch(_ textField: UITextField) {
        searchRequest?.cancel()
        operationQueue.cancelAllOperations()
        super.prepareForSearch(textField)
    }
    
    override func search(keyword: String) {
        let walletID = wallet.walletID
        searchRequest?.cancel()
        searchRequest = Task { [weak self, session, intent, displayZeroBalanceItems] in
            do {
                let comparator = TokenComparator<Web3TokenItem>(keyword: keyword)
                let localResults = try await session.web3Store.tokens.search(
                        walletID: walletID,
                        keyword: keyword,
                        includesZeroBalanceItems: displayZeroBalanceItems,
                        limit: nil
                    )
                    .sorted(using: comparator)
                let chainIDs = Set(localResults.compactMap(\.chainID))
                let localResultGroups = Group.web3Chains(ids: chainIDs)
                guard let self, !Task.isCancelled, self.trimmedKeyword == keyword else {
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
                let remote = try await session.client.http.searchWalletTokens(keyword: keyword)
                try Task.checkCancellation()
                try await self.reloadSearchResults(
                    keyword: keyword,
                    localResults: localResults,
                    remoteResults: remote,
                    comparator: comparator,
                )
            } catch {
                guard !Task.isCancelled, self?.trimmedKeyword == keyword else {
                    return
                }
                session.client.logs.reportWalletError(error, category: "Web3TokenSelector")
                self?.searchBoxView.isBusy = false
            }
        }
    }
    
    override func tokens(from allTokens: [Web3TokenItem], filteredBy group: Group) -> [Web3TokenItem] {
        switch group {
        case .byCategory:
            allTokens // Category grouping only works for SwapTokens
        case .byChain(let chain):
            allTokens.filter { (token) in
                token.chainID == chain.id
            }
        }
    }
    
    override func configureRecentCell(_ cell: ExploreRecentSearchCell, withToken token: Web3Token) {
        cell.setBadgeIcon { iconView in
            iconView.setIcon(web3Token: token)
        }
        cell.titleLabel.text = token.symbol
        cell.subtitleLabel.marketColor = .byValue(token.decimalUSDChange)
        cell.subtitleLabel.text = token.localizedUSDChange
    }
    
    override func configureTokenCell(_ cell: TradeTokenCell, withToken token: Web3Token) {
        cell.iconView.setIcon(web3Token: token)
        cell.maliciousWarningImageView.isHidden = !token.isMalicious
        cell.titleLabel.text = token.name
        cell.subtitleLabel.text = token.localizedBalanceWithSymbol
        if let tag = token.chainTag {
            cell.chainLabel.text = tag
            cell.chainLabel.isHidden = false
        } else {
            cell.chainLabel.isHidden = true
        }
    }
    
    override func pickUp(token: Web3TokenItem, from location: PickUpLocation) {
        super.pickUp(token: token, from: location)
        presentingViewController?.dismiss(animated: true) { [onSelected] in
            onSelected?(token)
        }
    }
    
    private func reloadSearchResults(
        keyword: String,
        localResults: [Web3TokenItem],
        remoteResults: [MixinToken],
        comparator: TokenComparator<Web3TokenItem>,
    ) async throws {
        let mixedSearchResults: (items: [Web3TokenItem], groups: OrderedSet<Group>)?
        if remoteResults.isEmpty {
            mixedSearchResults = nil
        } else {
            let walletID = wallet.walletID
            let supportedChains = try await session.web3Store.chains.chains(chainIDs: Array(supportedChainIDs))
            var allItems: [String: Web3TokenItem] = [:]
            for token in remoteResults {
                try Task.checkCancellation()
                guard let chain = supportedChains[token.chainID] else {
                    continue
                }
                let assetID = token.assetID
                let amount = try await session.web3Store.tokens.amount(walletID: walletID, assetID: assetID)
                let level = try await session.web3Store.tokens.level(walletID: walletID, assetID: assetID)
                let web3Token = Web3Token(
                    walletID: walletID,
                    assetID: assetID,
                    chainID: token.chainID,
                    assetKey: token.assetKey,
                    kernelAssetID: token.kernelAssetID,
                    symbol: token.symbol,
                    name: token.name,
                    precision: token.precision,
                    iconURL: token.iconURL,
                    amount: amount ?? "0",
                    usdPrice: token.usdPrice,
                    usdChange: token.usdChange,
                    level: level ?? Web3Reputation.Level.verified.rawValue,
                )
                let isHidden = try await session.web3Store.tokens.isHidden(walletID: walletID, assetID: assetID)
                allItems[assetID] = Web3TokenItem(token: web3Token, hidden: isHidden, chain: chain)
            }
            for item in localResults where allItems[item.assetID] == nil {
                allItems[item.assetID] = item
            }
            let sortedAllItems = allItems.values.sorted(using: comparator)
            let chainIDs = Set(sortedAllItems.map(\.chainID))
            let groups = Group.web3Chains(ids: chainIDs)
            mixedSearchResults = (sortedAllItems, groups)
        }
        try Task.checkCancellation()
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
