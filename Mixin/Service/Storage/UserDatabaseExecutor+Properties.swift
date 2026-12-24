import Foundation
import MixinClient

extension UserStore.Properties {
    
    static let globalMarketDidChangeNotification = Notification.Name("one.mixin.messenger.GlobalMarket.didChange")
    static let recentWalletSearchesDidChangeNotification = Notification.Name("one.mixin.messenger.RecentWalletSearch.didChange")
    
}

extension UserDatabaseExecutor {
    
    func globalMarket() async throws(DatabaseFailure) -> GlobalMarket? {
        try await properties.jsonObject(forKey: .globalMarket)
    }
    
    func setGlobalMarket(_ market: GlobalMarket) async throws {
        try await properties.set(jsonObject: market, forKey: .globalMarket)
        await MainActor.run {
            NotificationCenter.default.post(name: UserStore.Properties.globalMarketDidChangeNotification, object: market)
        }
    }
    
    func insertRecentSearch(_ item: RecentWalletSearch) async throws(DatabaseFailure) {
        try await properties.updateJSONObject(forKey: .walletRecentSearches) { (searches: inout [RecentWalletSearch]?) in
            var items = searches ?? []
            items.removeAll { $0 == item }
            items.insert(item, at: 0)
            searches = Array(items.prefix(5))
        }
        await MainActor.run {
            NotificationCenter.default.post(name: UserStore.Properties.recentWalletSearchesDidChangeNotification, object: self)
        }
    }
    
    func clearRecentWalletSearches() async throws(DatabaseFailure) {
        try await properties.delete(key: .walletRecentSearches)
        await MainActor.run {
            NotificationCenter.default.post(name: UserStore.Properties.recentWalletSearchesDidChangeNotification, object: self)
        }
    }
    
}
