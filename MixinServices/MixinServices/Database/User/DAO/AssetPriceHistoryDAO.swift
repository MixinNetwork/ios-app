import Foundation
import GRDB

public struct AssetPriceSyncMutation {
    
    public let clearGranularities: Set<Int>
    public let insertIgnoreItems: [AssetPriceHistory]
    public let upsertItems: [AssetPriceHistory]
    public let pruneCutoffs: [Int: Int64]
    public let syncState: AssetPriceSyncState
    
    public init(
        clearGranularities: Set<Int>,
        insertIgnoreItems: [AssetPriceHistory],
        upsertItems: [AssetPriceHistory],
        pruneCutoffs: [Int: Int64],
        syncState: AssetPriceSyncState,
    ) {
        self.clearGranularities = clearGranularities
        self.insertIgnoreItems = insertIgnoreItems
        self.upsertItems = upsertItems
        self.pruneCutoffs = pruneCutoffs
        self.syncState = syncState
    }
    
}

public final class AssetPriceHistoryDAO: UserDatabaseDAO {
    
    public static let shared = AssetPriceHistoryDAO()
    
    private static let sqliteBindChunkSize = 500
    private static let syncStateKeyPrefix = "asset_price_sync_state:"
    
    private let cacheVersionLock = NSLock()
    private weak var checkedDatabase: UserDatabase?

    public func ensureCacheVersion() throws {
        try cacheVersionLock.withLock {
            guard let database = UserDatabase.current else {
                throw CancellationError()
            }
            guard checkedDatabase !== database else {
                return
            }
            try database.writeAndReturnError { db in
                let key = "asset_price_cache_version"
                guard try Property.fetchOne(db, key: key)?.value != "2" else {
                    return
                }
                try db.execute(sql: """
                    DELETE FROM properties
                    WHERE key GLOB 'asset_prices:*'
                       OR key GLOB 'asset_price_sync_state:*'
                       OR key GLOB 'privacy_balance_delta:*'
                       OR key GLOB 'privacy_balance_sync_state:*'
                    """)
                try Property(key: key, value: "2", updatedAt: Date().toUTCString()).save(db)
            }
            checkedDatabase = database
        }
    }

    public func cachedPrices(assetIDs: [String], buckets: Set<Int64>) -> [String: [Int64: String]] {
        guard !assetIDs.isEmpty, let firstBucket = buckets.min() else {
            return [:]
        }
        var cached: [String: [Int64: String]] = [:]
        for granularity in AssetPriceHistory.Granularity.allCases {
            let prices = pricesSince(assetIDs: assetIDs, granularity: granularity.rawValue, fromBucket: firstBucket)
            for price in prices where buckets.contains(price.bucketAt) && cached[price.assetID]?[price.bucketAt] == nil {
                guard let value = Decimal(string: price.priceUSD, locale: .enUSPOSIX), value > 0 else {
                    continue
                }
                cached[price.assetID, default: [:]][price.bucketAt] = price.priceUSD
            }
        }
        return cached
    }

    public func syncStates(assetIDs: [String]) -> [AssetPriceSyncState] {
        properties(keys: assetIDs.map(Self.syncStateKey(assetID:))).compactMap(Self.decodeSyncState(property:))
    }
    
    public func pricesSince(
        assetIDs: [String],
        granularity: Int,
        fromBucket: Int64,
    ) -> [AssetPriceHistory] {
        let prefix = Self.priceKeyPrefix(granularity: granularity)
        let keys = assetIDs.map { prefix + $0 }
        var results: [AssetPriceHistory] = []
        for property in properties(keys: keys) {
            let assetID = String(property.key.dropFirst(prefix.count))
            guard let prices = try? JSONDecoder().decode([Int64: String].self, from: Data(property.value.utf8)) else {
                continue
            }
            for (bucket, price) in prices where bucket >= fromBucket {
                results.append(AssetPriceHistory(
                    assetID: assetID,
                    granularity: granularity,
                    bucketAt: bucket,
                    priceUSD: price,
                ))
            }
        }
        return results.sorted { $0.bucketAt < $1.bucketAt }
    }
    
    public func updateSyncResult(
        assetID: String,
        mutate: (AssetPriceSyncState) -> AssetPriceSyncMutation?,
    ) throws -> Bool {
        try db.writeAndReturnError { db in
            let key = Self.syncStateKey(assetID: assetID)
            let property = try Property.fetchOne(
                db,
                sql: "SELECT * FROM properties WHERE key = ? LIMIT 1",
                arguments: [key]
            )
            let latest = property.flatMap(Self.decodeSyncState(property:)) ?? AssetPriceSyncState(
                assetID: assetID,
                hourlySyncedTo: 0,
                hour6SyncedTo: 0,
                dailySyncedTo: 0,
                weeklySyncedTo: 0,
                allSyncedTo: 0,
                allSyncedFrom: 0,
            )
            guard let mutation = mutate(latest) else {
                return false
            }
            let inserts = Dictionary(grouping: mutation.insertIgnoreItems, by: \.granularity)
            let updates = Dictionary(grouping: mutation.upsertItems, by: \.granularity)
            let granularities = mutation.clearGranularities
                .union(inserts.keys)
                .union(updates.keys)
                .union(mutation.pruneCutoffs.keys)
            let updatedAt = Date().toUTCString()
            for granularity in granularities {
                let priceKey = Self.priceKeyPrefix(granularity: granularity) + assetID
                var prices: [Int64: String] = [:]
                if !mutation.clearGranularities.contains(granularity),
                   let stored = try Property.fetchOne(db, key: priceKey)
                {
                    prices = try JSONDecoder().decode([Int64: String].self, from: Data(stored.value.utf8))
                }
                for item in inserts[granularity] ?? [] where prices[item.bucketAt] == nil {
                    prices[item.bucketAt] = item.priceUSD
                }
                for item in updates[granularity] ?? [] {
                    prices[item.bucketAt] = item.priceUSD
                }
                if let cutoff = mutation.pruneCutoffs[granularity] {
                    prices = prices.filter { $0.key >= cutoff }
                }
                if prices.isEmpty {
                    try Property.deleteOne(db, key: priceKey)
                } else {
                    let value = String(decoding: try JSONEncoder().encode(prices), as: UTF8.self)
                    try Property(key: priceKey, value: value, updatedAt: updatedAt).save(db)
                }
            }
            let encodedState = [
                mutation.syncState.hourlySyncedTo,
                mutation.syncState.hour6SyncedTo,
                mutation.syncState.dailySyncedTo,
                mutation.syncState.weeklySyncedTo,
                mutation.syncState.allSyncedTo,
                mutation.syncState.allSyncedFrom,
            ].map(String.init).joined(separator: ",")
            try Property(key: key, value: encodedState, updatedAt: updatedAt).save(db)
            return true
        }
    }
    
    private func properties(keys: [String]) -> [Property] {
        var results: [Property] = []
        for start in stride(from: 0, to: keys.count, by: Self.sqliteBindChunkSize) {
            let chunk = Array(keys[start..<min(start + Self.sqliteBindChunkSize, keys.count)])
            let query: GRDB.SQL = "SELECT * FROM properties WHERE key IN \(chunk)"
            let properties: [Property] = db.select(with: query)
            results.append(contentsOf: properties)
        }
        return results
    }
    
    private static func priceKeyPrefix(granularity: Int) -> String {
        "asset_prices:\(granularity):"
    }
    
    private static func syncStateKey(assetID: String) -> String {
        "\(syncStateKeyPrefix)\(assetID)"
    }
    
    private static func decodeSyncState(property: Property) -> AssetPriceSyncState? {
        guard property.key.hasPrefix(syncStateKeyPrefix) else {
            return nil
        }
        let assetID = String(property.key.dropFirst(syncStateKeyPrefix.count))
        let parts = property.value.split(separator: ",", omittingEmptySubsequences: false)
        guard (4...6).contains(parts.count) else {
            return nil
        }
        guard
            let hourly = Int64(parts[0]),
            let hour6 = Int64(parts[1]),
            let daily = Int64(parts[2]),
            let weekly = Int64(parts[3])
        else {
            return nil
        }
        let all: Int64
        if parts.count >= 5 {
            guard let parsedAll = Int64(parts[4]) else {
                return nil
            }
            all = parsedAll
        } else {
            all = 0
        }
        let allSyncedFrom: Int64
        if parts.count >= 6 {
            guard let parsedAllFrom = Int64(parts[5]) else {
                return nil
            }
            allSyncedFrom = parsedAllFrom
        } else {
            allSyncedFrom = 0
        }
        return AssetPriceSyncState(
            assetID: assetID,
            hourlySyncedTo: hourly,
            hour6SyncedTo: hour6,
            dailySyncedTo: daily,
            weeklySyncedTo: weekly,
            allSyncedTo: all,
            allSyncedFrom: allSyncedFrom,
        )
    }
    
}
