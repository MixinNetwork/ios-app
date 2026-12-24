import UIKit
import MixinClient
import MixinFoundation

extension UserDefaultsService.ScopeAccessor where Scope == AppGroupUserDefaults.Global {
    
    var accountVerificationIntent: AccountVerificationIntent? {
        get { self[.accountVerificationIntent].flatMap(AccountVerificationIntent.init(rawValue:)) }
        nonmutating set { self[.accountVerificationIntent] = newValue?.rawValue }
    }
    
}

extension UserDefaultsService.ScopeAccessor where Scope == AppGroupUserDefaults.User {
    
    @MainActor
    var userInterfaceStyle: UIUserInterfaceStyle {
        get { UIUserInterfaceStyle(rawValue: self[.userInterfaceStyleRawValue]) ?? .unspecified }
        nonmutating set {
            self[.userInterfaceStyleRawValue] = newValue.rawValue
            NotificationCenter.default.post(
                name: AppGroupUserDefaults.User.didChangeUserInterfaceStyleNotification,
                object: nil,
            )
        }
    }
    
    @MainActor
    var cryptoMarketChangePeriod: MarketChangePeriod {
        get { MarketChangePeriod(rawValue: self[.cryptoMarketChangePeriodRawValue]) ?? .sevenDays }
        nonmutating set {
            self[.cryptoMarketChangePeriodRawValue] = newValue.rawValue
            NotificationCenter.default.post(
                name: AppGroupUserDefaults.User.marketChangePeriodDidChangeNotification,
                object: nil,
            )
        }
    }
    
    @MainActor
    var marketColorAppearance: MarketColorAppearance {
        get { MarketColorAppearance(rawValue: self[.marketColorAppearanceRawValue]) ?? .greenUpRedDown }
        nonmutating set {
            self[.marketColorAppearanceRawValue] = newValue.rawValue
            MarketColor.appearance = newValue
            NotificationCenter.default.post(
                name: AppGroupUserDefaults.User.marketColorAppearanceDidChangeNotification,
                object: nil,
            )
        }
    }
    
    var recentSearches: [RecentSearch] {
        self[.recentSearchItems].compactMap(RecentSearch.init(rawValue:))
    }
    
    func insertRecentSearch(_ item: RecentSearch) {
        let data = item.rawValue
        modify(.recentSearchItems) { items in
            if let index = items.firstIndex(of: data) {
                items.remove(at: index)
            }
            items.insert(data, at: 0)
            if items.count > 4 {
                items.removeLast(items.count - 4)
            }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: AppGroupUserDefaults.User.recentSearchesDidChangeNotification,
                object: nil,
            )
        }
    }
    
    func removeAllRecentSearches() {
        self[.recentSearchItems] = []
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: AppGroupUserDefaults.User.recentSearchesDidChangeNotification,
                object: nil,
            )
        }
    }
    
    func insertRecentlyUsedAppID(_ id: String) {
        let maxCount = 12
        modify(.recentlyUsedAppIDs) { ids in
            ids.removeAll { $0 == id }
            ids.insert(id, at: 0)
            if ids.count > maxCount {
                ids.removeLast(ids.count - maxCount)
            }
        }
    }
    
    var recentMarketSearches: [RecentMarketSearch] {
        self[.recentMarketSearchItems].compactMap(RecentMarketSearch.init(rawValue:))
    }
    
    func insertRecentMarketSearch(_ item: RecentMarketSearch) {
        let data = item.rawValue
        modify(.recentMarketSearchItems) { items in
            if let index = items.firstIndex(of: data) {
                items.remove(at: index)
            }
            items.insert(data, at: 0)
            if items.count > 6 {
                items.removeLast(items.count - 6)
            }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: AppGroupUserDefaults.User.recentMarketSearchesDidChangeNotification,
                object: nil,
            )
        }
    }
    
    func removeAllRecentMarketSearches() {
        self[.recentMarketSearchItems] = []
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: AppGroupUserDefaults.User.recentMarketSearchesDidChangeNotification,
                object: nil,
            )
        }
    }
    
    var collectibleContent: CollectibleDisplayContent {
        get { CollectibleDisplayContent(rawValue: self[.collectibleContentRawValue]) ?? .item }
        nonmutating set { self[.collectibleContentRawValue] = newValue.rawValue }
    }
    
    var collectibleOrdering: CollectibleDisplayOrdering {
        get { CollectibleDisplayOrdering(rawValue: self[.collectibleOrderingRawValue]) ?? .recent }
        nonmutating set { self[.collectibleOrderingRawValue] = newValue.rawValue }
    }
    
}
