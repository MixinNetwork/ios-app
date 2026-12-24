import Foundation
import GRDB

public struct Property: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public enum Key: String, Sendable {
        case iterator
        case snapshotOffset = "snapshot_offset"
        case globalMarket = "global_market"
        case mixinSwapRecentSendIDs = "mixin_swap_recent_send"
        case mixinSwapRecentReceiveIDs = "mixin_swap_recent_receive"
        case transferRecentAssetIDs = "transfer_recent_assets"
        case cashAccount = "cash_account"
        case earnProducts = "earn_products"
        case walletBanners = "wallet_banners"
        case walletRecentSearches = "wallet_recent_searches"
    }
    
    public static let databaseTableName = "properties"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let key: String
    public var value: String
    public var updatedAt: String
    
    static func desktopSessionKey(loginID: String) -> String {
        "desktop-session:\(loginID)"
    }
    
    public init(
        key: String,
        value: String,
        updatedAt: String,
    ) {
        self.key = key
        self.value = value
        self.updatedAt = updatedAt
    }
    
    public enum CodingKeys: String, CodingKey {
        case key
        case value
        case updatedAt = "updated_at"
    }
    
}
