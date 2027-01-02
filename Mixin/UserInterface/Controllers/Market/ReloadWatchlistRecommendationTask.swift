import Foundation
import MixinClient
import MixinFoundation

struct ReloadWatchlistRecommendationTask: WalletTask {
    
    @MainActor private static var lastReloadingDate: [WatchlistSubCategory: Date] = [:]
    
    let category: WatchlistSubCategory
    let retryPolicy = ManagedTaskQueue.RetryPolicy(
        maxAttempts: nil,
        shouldRetry: { $0 is BotAPIError },
    )
    
    var key: String {
        "reload-watchlist-rcmd-\(category.rawValue)"
    }
    
    private let refreshInterval: TimeInterval = .hour
    
    func run(in session: SignedInSession) async throws {
        let nextReloadingDate = await MainActor.run {
            (Self.lastReloadingDate[category] ?? .distantPast).addingTimeInterval(refreshInterval)
        }
        guard nextReloadingDate.timeIntervalSinceNow <= 0 else {
            session.client.logs.general.debug(
                category: "ReloadWatchlistRcmd",
                message: "Not reloading \(category.rawValue) before \(nextReloadingDate)",
            )
            return
        }
        session.client.logs.general.debug(
            category: "ReloadWatchlistRcmd",
            message: "Reload \(category.rawValue)",
        )
        switch category {
        case .crypto:
            let markets = try await session.route.markets.markets(
                category: .featured,
                topMoversDuration: nil,
                limit: nil,
            )
            try Task.checkCancellation()
            let records = try markets.map {
                try UserStore.MarketRecord(record: $0, coinID: $0.coinID, assetIDs: $0.assetIDs ?? [])
            }
            try await session.client.saveMarkets(
                records,
                list: .category(Market.DatabaseCategory.featured.rawValue),
                createdAt: Date().rfc3339String(),
            )
            await MainActor.run {
                Self.lastReloadingDate[.crypto] = Date()
                NotificationCenter.default.post(
                    name: MarketDAO.didUpdateNotification,
                    object: nil,
                    userInfo: [MarketDAO.UserInfoKey.dataSource: MarketDAO.DataSource.categorized(.featured)],
                )
            }
            session.client.logs.general.debug(
                category: "ReloadWatchlistRcmd",
                message: "Updated for cryptos",
            )
        case .perps:
            let markets = try await session.route.perps.markets(category: .featured)
            try Task.checkCancellation()
            try await session.perpsStore.markets.save(markets: markets, dataSource: .featured)
            await MainActor.run {
                Self.lastReloadingDate[.perps] = Date()
            }
            session.client.logs.general.debug(
                category: "ReloadWatchlistRcmd",
                message: "Updated for perps",
            )
        }
    }
    
}
