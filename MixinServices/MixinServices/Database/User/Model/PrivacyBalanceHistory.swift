import Foundation
import GRDB

public struct PrivacyBalanceHourlyDelta: Equatable {
    
    public static let baselineBucket: Int64 = 0
    
    public let kernelAssetID: String
    public let bucketHour: Int64
    public let deltaAmount: String
    
    public init(kernelAssetID: String, bucketHour: Int64, deltaAmount: String) {
        self.kernelAssetID = kernelAssetID
        self.bucketHour = bucketHour
        self.deltaAmount = deltaAmount
    }
    
}

extension PrivacyBalanceHourlyDelta: Codable, DatabaseColumnConvertible, MixinFetchableRecord, MixinEncodableRecord {
    
    public enum CodingKeys: String, CodingKey {
        case kernelAssetID = "kernel_asset_id"
        case bucketHour = "bucket_hour"
        case deltaAmount = "delta_amount"
    }
    
}

extension PrivacyBalanceHourlyDelta: TableRecord, PersistableRecord {
    
    public static let databaseTableName = "privacy_balance_hourly_deltas"
    
}

public struct PrivacyBalanceSyncState: Equatable {
    
    public let userID: String
    public let lastSequence: Int64
    public let anchorHour: Int64
    public let syncedToHour: Int64
    public let lastPrunedAt: Int64
    public let completed: Bool
    
    public init(
        userID: String,
        lastSequence: Int64,
        anchorHour: Int64,
        syncedToHour: Int64,
        lastPrunedAt: Int64,
        completed: Bool,
    ) {
        self.userID = userID
        self.lastSequence = lastSequence
        self.anchorHour = anchorHour
        self.syncedToHour = syncedToHour
        self.lastPrunedAt = lastPrunedAt
        self.completed = completed
    }
    
}

public struct PrivacyAssetMeta: Decodable, MixinFetchableRecord {
    
    public enum CodingKeys: String, CodingKey {
        case assetID = "asset_id"
        case kernelAssetID = "kernel_asset_id"
        case balance
        case priceUSD = "price_usd"
        case changeUSD = "change_usd"
        case hidden
    }
    
    public let assetID: String
    public let kernelAssetID: String
    public let balance: String
    public let priceUSD: String
    public let changeUSD: String
    public let hidden: Bool?
    
}

public struct OutputAmount: Decodable, MixinFetchableRecord {
    
    public enum CodingKeys: String, CodingKey {
        case asset
        case amount
        case inscriptionHash = "inscription_hash"
    }
    
    public let asset: String
    public let amount: String
    public let inscriptionHash: String?
    
}
