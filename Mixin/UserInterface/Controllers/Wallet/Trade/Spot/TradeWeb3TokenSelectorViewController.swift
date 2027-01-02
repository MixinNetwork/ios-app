import UIKit
import MixinClient
import MixinFoundation
import OrderedCollections

final class TradeWeb3TokenSelectorViewController: TradeTokenSelectorViewController {
    
    private let wallet: Web3Wallet
    private let supportedChainIDs: Set<String>
    
    init(
        session: SignedInSession,
        wallet: Web3Wallet,
        supportedChainIDs: Set<String>,
        intent: TokenSelectorIntent,
        selectedAssetID: String?,
        defaultTokens: [BalancedSwapToken],
        stockTokens: [BalancedSwapToken],
    ) {
        let supportedDefaultTokens = defaultTokens.filter { token in
            if let chainID = token.chain.chainID {
                supportedChainIDs.contains(chainID)
            } else {
                false
            }
        }
        let supportedStockTokens = stockTokens.filter { token in
            if let chainID = token.chain.chainID {
                supportedChainIDs.contains(chainID)
            } else {
                false
            }
        }
        self.wallet = wallet
        self.supportedChainIDs = supportedChainIDs
        super.init(
            session: session,
            intent: intent,
            selectedAssetID: selectedAssetID,
            defaultTokens: supportedDefaultTokens,
            stockTokens: supportedStockTokens,
        )
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        operationQueue.cancelAllOperations()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        let walletID = wallet.walletID
        let hasStockTokens = !stockTokens.isEmpty
        var remoteTokens = self.defaultTokens
        Task { [session, recentAssetIDsKey, supportedChainIDs] in
            do {
                let comparator = TokenComparator<BalancedSwapToken>(keyword: nil)
                // No need to filter with `supportedChainIDs`, the `walletID` will do
                // Unsupported tokens will not exist with the `walletID`
                var tokens = try await session.web3Store.tokens
                    .notHiddenTokens(
                        walletID: walletID,
                        includesZeroBalanceItems: true,
                        limit: nil
                    )
                    .compactMap(BalancedSwapToken.init(tokenItem:))
                var tokensMap = tokens.reduce(into: [:]) { results, token in
                    results[token.assetID] = token
                }
                remoteTokens.removeAll { token in
                    if tokensMap[token.assetID] != nil {
                        true
                    } else if let chainID = token.chain.chainID {
                        !supportedChainIDs.contains(chainID)
                    } else {
                        true
                    }
                }
                tokens.append(contentsOf: remoteTokens.sorted(using: comparator))
                for token in remoteTokens {
                    tokensMap[token.assetID] = token
                }
                let chainIDs = Set(tokens.compactMap(\.chain.chainID))
                var groups = Group.web3Chains(ids: chainIDs)
                if hasStockTokens {
                    groups.insert(.byCategory(.stock), at: 0)
                }
                
                let recentAssetIDs: [String] = try await session.client.properties.jsonObject(forKey: recentAssetIDsKey) ?? []
                let recentTokens = recentAssetIDs.compactMap { id in
                    tokensMap[id]
                }
                let recentTokenChanges: [String: TokenChange] = try await session.client.priceChanges(assetIDs: recentAssetIDs)
                    .compactMapValues(TokenChange.init(change:))
                
                self.recentTokens = recentTokens
                self.recentTokenChanges = recentTokenChanges
                self.defaultTokens = tokens
                self.defaultGroups = groups
                self.collectionView.reloadData()
                self.reloadGroupSelection()
                self.reloadTokenSelection()
                self.collectionView.checkEmpty(
                    dataCount: tokens.count,
                    text: R.string.localizable.dont_have_assets(),
                    photo: R.image.emptyIndicator.ic_hidden_assets()!
                )
            } catch {
                session.client.logs.reportWalletError(error, category: "TradeWeb3TokenSelectorViewController")
            }
        }
    }
    
    override func search(keyword: String) {
        let walletID = wallet.walletID
        searchRequest?.cancel()
        searchRequest = Task { [weak self, session] in
            do {
                guard !Task.isCancelled else {
                    return
                }
                let comparator = TokenComparator<BalancedSwapToken>(keyword: keyword)
                let localResults = try await session.web3Store.tokens
                    .search(
                        walletID: walletID,
                        keyword: keyword,
                        includesZeroBalanceItems: true,
                        limit: nil
                    )
                    .compactMap(BalancedSwapToken.init(tokenItem:))
                    .sorted(using: comparator)
                let chainIDs = Set(localResults.compactMap(\.chain.chainID))
                let localResultGroups = Group.web3Chains(ids: chainIDs)
                
                guard !Task.isCancelled else {
                    return
                }
                guard let self, self.trimmedKeyword == keyword else {
                    return
                }
                let groupBeforeSearch = self.selectedGroup
                self.searchResultsKeyword = keyword
                self.searchResults = localResults
                self.searchResultGroups = localResultGroups
                if let group = groupBeforeSearch, localResultGroups.contains(group) {
                    self.tokensForSelectedGroup = self.tokens(from: localResults, filteredBy: group)
                } else {
                    self.selectedGroup = nil
                    self.tokensForSelectedGroup = nil
                }
                self.collectionView.reloadData()
                self.reloadGroupSelection()
                self.reloadTokenSelection()
                
                let remoteResults = try await session.route.spot.search(keyword: keyword, source: .web3)
                try Task.checkCancellation()
                try await self.reloadSearchResults(
                    keyword: keyword,
                    groupBeforeSearch: groupBeforeSearch,
                    localResults: localResults,
                    remoteResults: remoteResults,
                    comparator: comparator,
                )
            } catch {
                guard !Task.isCancelled, let self, self.trimmedKeyword == keyword else {
                    return
                }
                session.client.logs.reportWalletError(error, category: "TradeWeb3TokenSelectorViewController")
                self.searchBoxView.isBusy = false
            }
        }
    }
    
    private func reloadSearchResults(
        keyword: String,
        groupBeforeSearch: Group?,
        localResults: [BalancedSwapToken],
        remoteResults: [SwapToken],
        comparator: TokenComparator<BalancedSwapToken>,
    ) async throws {
        try Task.checkCancellation()
        let mixedSearchResults: (items: [BalancedSwapToken], groups: OrderedSet<Group>)?
        if remoteResults.isEmpty {
            mixedSearchResults = nil
        } else {
            let localResultsMap = localResults.reduce(into: [:]) { results, token in
                results[token.assetID] = token
            }
            let walletID = wallet.walletID
            let ids = remoteResults.map(\.assetID)
            let items = try await session.web3Store.tokens.tokenItems(walletID: walletID, ids: ids)
            let balances = Dictionary(uniqueKeysWithValues: items.map { ($0.assetID, $0.decimalBalance) })
            var hasStockTokens = false
            var allItems: [String: BalancedSwapToken] = remoteResults.reduce(into: [:]) { result, token in
                guard let chainID = token.chain.chainID, supportedChainIDs.contains(chainID) else {
                    return
                }
                let assetID = token.assetID
                let localResult = localResultsMap[assetID]
                let balance = localResult?.decimalBalance ?? balances[assetID] ?? 0
                hasStockTokens = hasStockTokens || token.category == .stock
                result[assetID] = BalancedSwapToken(
                    token: token,
                    balance: balance,
                    usdPrice: localResult?.decimalUSDPrice ?? 0,
                    isMalicious: localResult?.isMalicious ?? false,
                )
            }
            for item in localResults where allItems[item.assetID] == nil {
                allItems[item.assetID] = item
            }
            let sortedAllItems = allItems.values.sorted(using: comparator)
            let chainIDs = Set(sortedAllItems.compactMap(\.chain.chainID))
            var groups = Group.web3Chains(ids: chainIDs)
            if hasStockTokens {
                groups.insert(.byCategory(.stock), at: 0)
            }
            mixedSearchResults = (sortedAllItems, groups)
        }
        guard self.trimmedKeyword == keyword else {
            return
        }
        if let mixedSearchResults {
            self.searchResultsKeyword = keyword
            self.searchResults = mixedSearchResults.items
            self.searchResultGroups = mixedSearchResults.groups
            if let group = self.selectedGroup ?? groupBeforeSearch,
               mixedSearchResults.groups.contains(group)
            {
                self.selectedGroup = group
                self.tokensForSelectedGroup = self.tokens(
                    from: mixedSearchResults.items,
                    filteredBy: group
                )
            } else {
                self.selectedGroup = nil
                self.tokensForSelectedGroup = nil
            }
            self.collectionView.reloadData()
            self.reloadGroupSelection()
            self.reloadTokenSelection()
        }
        self.searchBoxView.isBusy = false
        self.collectionView.checkEmpty(
            dataCount: self.searchResults?.count ?? 0,
            text: R.string.localizable.no_results(),
            photo: R.image.emptyIndicator.ic_search_result()!
        )
    }
    
}
