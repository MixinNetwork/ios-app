import Foundation
import MixinClient
import MixinFoundation

@MainActor
protocol WalletSearchModelController {
    
    var session: SignedInSession { get }
    
    associatedtype Item: ValuableToken & OnChainToken & ChangeReportingToken & ComparableToken
    
    var supportedCategories: [WalletSearchCategory] { get }
    
    func search(keyword: String, category: WalletSearchCategory, limit: Int?) async throws -> [WalletSearchItem<Item>]?
    func recentItems() async throws -> [WalletSearchItem<Item>]
    func reportUserSelection(token item: Item)
    
}

extension WalletSearchModelController {
    
    func insertRecentSearch(_ item: RecentWalletSearch) {
        Task { [client = session.client] in
            do {
                try await client.insertRecentSearch(item)
            } catch {
                client.logs.reportWalletError(error, category: "WalletSearchModelController")
            }
        }
    }
    
}

final class PrivacyWalletSearchModelController: WalletSearchModelController {
    
    protocol Delegate: AnyObject {
        func privacyWalletSearchModelController(_ controller: PrivacyWalletSearchModelController, didSelectToken token: MixinTokenItem)
    }
    
    let session: SignedInSession
    let supportedCategories = WalletSearchCategory.allCases
    
    weak var delegate: Delegate?
    
    init(session: SignedInSession) {
        self.session = session
    }
    
    func search(
        keyword: String,
        category: WalletSearchCategory,
        limit: Int?,
    ) async throws -> [WalletSearchItem<Item>]? {
        switch category {
        case .all:
            return nil
        case .tokens:
            var tokens = try await session.client.searchTokens(
                keyword: keyword,
                includesZeroBalanceItems: true,
                sorting: limit != nil,
                limit: limit,
            )
            if limit == nil {
                tokens.sort(using: TokenComparator<Item>(keyword: keyword))
            }
            return tokens.map { .token($0) }
        case .perps:
            let positions = try await session.perpsStore.positions.search(
                walletID: Wallet.privacy.tradingWalletID(userID: session.client.userID),
                keyword: keyword,
                limit: limit,
            )
            var results: [WalletSearchItem<Item>] = []
            for position in positions {
                if let market = try await session.perpsStore.markets.market(marketID: position.marketID) {
                    results.append(.perps(position, market))
                }
            }
            return results
        case .earn:
            let products: [EarnProduct] = try await session.client.properties.jsonObject(forKey: .earnProducts) ?? []
            guard !products.isEmpty else {
                return nil
            }
            let tokens = try await session.client.tokenItems(with: products.map(\.assetID))
            let byID = Dictionary(uniqueKeysWithValues: tokens.map { ($0.assetID, $0) })
            let matches = products.lazy.compactMap { product -> WalletSearchItem<Item>? in
                guard let token = byID[product.assetID],
                      [token.name, token.symbol, product.productionID]
                        .contains(where: { $0.localizedCaseInsensitiveContains(keyword) })
                else {
                    return nil
                }
                return .earn(WalletSearchEarnViewModel(product: product, token: token))
            }
            return Array(matches.prefix(limit ?? Int.max))
        case .collectibles:
            let outputs: [InscriptionOutput] = try await session.client.inscriptionOutputs(
                hash: nil,
                keyword: keyword,
                limit: limit,
            )
            return outputs.map { .collectible($0) }
        }
    }
    
    func recentItems() async throws -> [WalletSearchItem<Item>] {
        let client = session.client
        let searches: [RecentWalletSearch] = try await client.properties.jsonObject(forKey: .walletRecentSearches) ?? []
        let earnings: [EarnProduct] = try await client.properties.jsonObject(forKey: .earnProducts) ?? []
        var results: [WalletSearchItem<Item>] = []
        for recent in searches {
            switch recent {
            case .token(let assetID):
                if let token = try await client.tokenItem(assetID: assetID), token.isDisplayable {
                    results.append(.token(token))
                }
            case .earn(let productionID):
                if let product = earnings.first(where: { $0.productionID == productionID }),
                   let token = try await client.tokenItem(assetID: product.assetID)
                {
                    results.append(.earn(WalletSearchEarnViewModel(product: product, token: token)))
                }
            case .collectible(let hash):
                let outputs: [InscriptionOutput] = try await client.inscriptionOutputs(hash: hash, keyword: nil, limit: 1)
                if let output = outputs.first {
                    results.append(.collectible(output))
                }
            }
        }
        return results
    }
    
    func reportUserSelection(token item: MixinTokenItem) {
        delegate?.privacyWalletSearchModelController(self, didSelectToken: item)
    }
    
}

final class CommonWalletSearchModelController: WalletSearchModelController {
    
    protocol Delegate: AnyObject {
        func commonWalletSearchModelController(_ controller: CommonWalletSearchModelController, didSelectToken token: Web3TokenItem)
    }
    
    let session: SignedInSession
    let wallet: Web3Wallet
    let supportedCategories: [WalletSearchCategory] = [.all, .tokens]
    
    weak var delegate: Delegate?
    
    init(session: SignedInSession, wallet: Web3Wallet) {
        self.session = session
        self.wallet = wallet
    }
    
    func search(
        keyword: String,
        category: WalletSearchCategory,
        limit: Int?,
    ) async throws -> [WalletSearchItem<Item>]? {
        switch category {
        case .tokens:
            return try await session.web3Store.tokens.search(
                walletID: wallet.walletID,
                keyword: keyword,
                includesZeroBalanceItems: true,
                limit: nil,
            )
            .sorted(using: TokenComparator<Item>(keyword: keyword))
            .prefix(limit ?? .max)
            .map { .token($0) }
        case .all, .perps, .earn, .collectibles:
            return nil
        }
    }
    
    func recentItems() async throws -> [WalletSearchItem<Item>] {
        let searches: [RecentWalletSearch] = try await session.client.properties.jsonObject(forKey: .walletRecentSearches) ?? []
        var results: [WalletSearchItem<Item>] = []
        for recent in searches {
            switch recent {
            case .token(let assetID):
                if let token = try await session.web3Store.tokens.token(walletID: wallet.walletID, assetID: assetID) {
                    results.append(.token(token))
                }
            case .earn, .collectible:
                break
            }
        }
        return results
    }
    
    func reportUserSelection(token item: Web3TokenItem) {
        delegate?.commonWalletSearchModelController(self, didSelectToken: item)
    }
    
}
