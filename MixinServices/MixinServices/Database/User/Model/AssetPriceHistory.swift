import Foundation
import GRDB

public struct AssetPriceHistory: Equatable {
    
    public enum Granularity: Int, CaseIterable, Codable {
        case hourly = 1
        case hour6 = 2
        case daily = 3
        case weekly = 4
        case all = 5
    }
    
    public let assetID: String
    public let granularity: Int
    public let bucketAt: Int64
    public let priceUSD: String
    
    public init(assetID: String, granularity: Int, bucketAt: Int64, priceUSD: String) {
        self.assetID = assetID
        self.granularity = granularity
        self.bucketAt = bucketAt
        self.priceUSD = priceUSD
    }
    
}

extension AssetPriceHistory: Codable, DatabaseColumnConvertible, MixinFetchableRecord, MixinEncodableRecord {
    
    public enum CodingKeys: String, CodingKey {
        case assetID = "asset_id"
        case granularity
        case bucketAt = "bucket_at"
        case priceUSD = "price_usd"
    }
    
}

extension AssetPriceHistory: TableRecord, PersistableRecord {
    
    public static let databaseTableName = "asset_price_histories"
    
}

public struct AssetPriceSyncState: Equatable {
    
    public let assetID: String
    public let hourlySyncedTo: Int64
    public let hour6SyncedTo: Int64
    public let dailySyncedTo: Int64
    public let weeklySyncedTo: Int64
    public let allSyncedTo: Int64
    public let allSyncedFrom: Int64
    
    public init(
        assetID: String,
        hourlySyncedTo: Int64,
        hour6SyncedTo: Int64,
        dailySyncedTo: Int64,
        weeklySyncedTo: Int64,
        allSyncedTo: Int64,
        allSyncedFrom: Int64 = 0,
    ) {
        self.assetID = assetID
        self.hourlySyncedTo = hourlySyncedTo
        self.hour6SyncedTo = hour6SyncedTo
        self.dailySyncedTo = dailySyncedTo
        self.weeklySyncedTo = weeklySyncedTo
        self.allSyncedTo = allSyncedTo
        self.allSyncedFrom = allSyncedFrom
    }
    
    public func syncedTo(granularity: Int) -> Int64 {
        switch granularity {
        case AssetPriceHistory.Granularity.hourly.rawValue:
            hourlySyncedTo
        case AssetPriceHistory.Granularity.hour6.rawValue:
            hour6SyncedTo
        case AssetPriceHistory.Granularity.daily.rawValue:
            dailySyncedTo
        case AssetPriceHistory.Granularity.weekly.rawValue:
            weeklySyncedTo
        case AssetPriceHistory.Granularity.all.rawValue:
            allSyncedTo
        default:
            0
        }
    }
    
    public func updating(
        granularity: Int,
        syncedTo: Int64,
        allSyncedFrom: Int64? = nil,
    ) -> AssetPriceSyncState {
        let nextAllSyncedFrom = allSyncedFrom ?? self.allSyncedFrom
        switch granularity {
        case AssetPriceHistory.Granularity.hourly.rawValue:
            return AssetPriceSyncState(
                assetID: assetID,
                hourlySyncedTo: syncedTo,
                hour6SyncedTo: hour6SyncedTo,
                dailySyncedTo: dailySyncedTo,
                weeklySyncedTo: weeklySyncedTo,
                allSyncedTo: allSyncedTo,
                allSyncedFrom: nextAllSyncedFrom,
            )
        case AssetPriceHistory.Granularity.hour6.rawValue:
            return AssetPriceSyncState(
                assetID: assetID,
                hourlySyncedTo: hourlySyncedTo,
                hour6SyncedTo: syncedTo,
                dailySyncedTo: dailySyncedTo,
                weeklySyncedTo: weeklySyncedTo,
                allSyncedTo: allSyncedTo,
                allSyncedFrom: nextAllSyncedFrom,
            )
        case AssetPriceHistory.Granularity.daily.rawValue:
            return AssetPriceSyncState(
                assetID: assetID,
                hourlySyncedTo: hourlySyncedTo,
                hour6SyncedTo: hour6SyncedTo,
                dailySyncedTo: syncedTo,
                weeklySyncedTo: weeklySyncedTo,
                allSyncedTo: allSyncedTo,
                allSyncedFrom: nextAllSyncedFrom,
            )
        case AssetPriceHistory.Granularity.weekly.rawValue:
            return AssetPriceSyncState(
                assetID: assetID,
                hourlySyncedTo: hourlySyncedTo,
                hour6SyncedTo: hour6SyncedTo,
                dailySyncedTo: dailySyncedTo,
                weeklySyncedTo: syncedTo,
                allSyncedTo: allSyncedTo,
                allSyncedFrom: nextAllSyncedFrom,
            )
        case AssetPriceHistory.Granularity.all.rawValue:
            return AssetPriceSyncState(
                assetID: assetID,
                hourlySyncedTo: hourlySyncedTo,
                hour6SyncedTo: hour6SyncedTo,
                dailySyncedTo: dailySyncedTo,
                weeklySyncedTo: weeklySyncedTo,
                allSyncedTo: syncedTo,
                allSyncedFrom: nextAllSyncedFrom,
            )
        default:
            return self
        }
    }
    
}

public struct PrivacyAssetBalance: Decodable, MixinFetchableRecord {
    
    public enum CodingKeys: String, CodingKey {
        case assetID = "asset_id"
        case balance
        case priceUSD = "price_usd"
        case changeUSD = "change_usd"
    }
    
    public let assetID: String
    public let balance: String
    public let priceUSD: String
    public let changeUSD: String
    
    public init(assetID: String, balance: String, priceUSD: String, changeUSD: String) {
        self.assetID = assetID
        self.balance = balance
        self.priceUSD = priceUSD
        self.changeUSD = changeUSD
    }
    
}
