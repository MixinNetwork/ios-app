import UIKit
import OrderedCollections
import Alamofire
import MixinServices

final class TradeWeb3TokenSelectorViewController: TradeTokenSelectorViewController {
    
    override var searchKeyword: String {
        rawTrimmedKeyword
    }
    
    private let wallet: Web3Wallet
    private let supportedChainIDs: Set<String>
    
    init(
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
        queue.async { [recentAssetIDsKey, supportedChainIDs] in
            let comparator = TokenComparator<BalancedSwapToken>(keyword: nil)
            var tokens = Web3TokenDAO.shared
                .notHiddenTokens(
                    walletID: walletID,
                    includesZeroBalanceItems: true,
                    limit: nil
                )
                .filter { supportedChainIDs.contains($0.chainID) && $0.isTronTransferSupported }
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
            
            let recentAssetIDs = PropertiesDAO.shared.jsonObject(
                forKey: recentAssetIDsKey,
                type: [String].self
            ) ?? []
            let recentTokens = recentAssetIDs.compactMap { id in
                tokensMap[id]
            }
            let recentTokenChanges: [String: TokenChange] = MarketDAO.shared
                .priceChangePercentage24H(assetIDs: recentAssetIDs)
                .compactMapValues(TokenChange.init(change:))
            
            DispatchQueue.main.async {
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
            }
        }
    }
    
    override func search(keyword: String) {
        let walletID = wallet.walletID
        let supportedChainIDs = self.supportedChainIDs
        let op = BlockOperation()
        op.addExecutionBlock { [unowned op, weak self, queue] in
            guard !op.isCancelled else {
                return
            }
            let comparator = TokenComparator<BalancedSwapToken>(keyword: keyword)
            let localResults = Web3TokenDAO.shared
                .search(
                    walletID: walletID,
                    keyword: keyword,
                    includesZeroBalanceItems: true,
                    limit: nil
                )
                .filter { supportedChainIDs.contains($0.chainID) && $0.isTronTransferSupported }
                .compactMap(BalancedSwapToken.init(tokenItem:))
                .sorted(using: comparator)
            let chainIDs = Set(localResults.compactMap(\.chain.chainID))
            let localResultGroups = Group.web3Chains(ids: chainIDs)
            
            guard !op.isCancelled else {
                return
            }
            DispatchQueue.main.async {
                guard let self, self.searchKeyword == keyword else {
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
                
                self.searchRequest = RouteAPI.search(
                    keyword: keyword,
                    source: .web3,
                    queue: queue,
                ) { [weak self] result in
                    switch result {
                    case .success(let remoteResults):
                        self?.reloadSearchResults(
                            keyword: keyword,
                            groupBeforeSearch: groupBeforeSearch,
                            localResults: localResults,
                            remoteResults: remoteResults,
                            comparator: comparator,
                        )
                    case .failure(.emptyResponse):
                        self?.reloadSearchResults(
                            keyword: keyword,
                            groupBeforeSearch: groupBeforeSearch,
                            localResults: localResults,
                            remoteResults: [],
                            comparator: comparator,
                        )
                    case .failure:
                        break
                    }
                }
            }
        }
        operationQueue.addOperation(op)
    }
    
    private func reloadSearchResults(
        keyword: String,
        groupBeforeSearch: Group?,
        localResults: [BalancedSwapToken],
        remoteResults: [SwapToken],
        comparator: TokenComparator<BalancedSwapToken>,
    ) {
        assert(!Thread.isMainThread)
        let mixedSearchResults: (items: [BalancedSwapToken], groups: OrderedSet<Group>)?
        if remoteResults.isEmpty {
            mixedSearchResults = nil
        } else {
            let localResultsMap = localResults.reduce(into: [:]) { results, token in
                results[token.assetID] = token
            }
            let walletID = wallet.walletID
            var hasStockTokens = false
            var allItems: [String: BalancedSwapToken] = remoteResults.reduce(into: [:]) { result, token in
                guard let chainID = token.chain.chainID, supportedChainIDs.contains(chainID) else {
                    return
                }
                if chainID == ChainID.tron,
                   token.assetID != AssetID.trx,
                   !token.address.isEmpty,
                   !TronAddress.isValid(token.address)
                {
                    return
                }
                let assetID = token.assetID
                let localResult = localResultsMap[assetID]
                let balance = localResult?.decimalBalance ?? {
                    if let amount = Web3TokenDAO.shared.amount(walletID: walletID, assetID: assetID) {
                        Decimal(string: amount, locale: .enUSPOSIX) ?? 0
                    } else {
                        0
                    }
                }()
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
        DispatchQueue.main.async {
            guard self.searchKeyword == keyword else {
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
    
}
