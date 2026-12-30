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
    private static let cacheVersionKey = "asset_price_cache_version"
    private static let cacheVersion = "5"
    private static let syncStateKeyPrefix = "asset_price_sync_state:"
    
    private let cacheVersionLock = NSLock()
    private weak var checkedDatabase: Database?
    
    public func ensureCacheVersion(
        database: Database,
        shouldCommit: () -> Bool,
    ) throws {
        try cacheVersionLock.withLock {
            guard checkedDatabase !== database else {
                return
            }
            try database.writeAndReturnError { db in
                guard shouldCommit() else {
                    throw CancellationError()
                }
                guard try Property.fetchOne(db, key: Self.cacheVersionKey)?.value != Self.cacheVersion else {
                    return
                }
                try db.execute(sql: "DELETE FROM asset_price_histories")
                try db.execute(
                    sql: "DELETE FROM properties WHERE key GLOB ?",
                    arguments: [Self.syncStateKeyPrefix + "*"],
                )
                try Property(
                    key: Self.cacheVersionKey,
                    value: Self.cacheVersion,
                    updatedAt: Date().toUTCString(),
                ).save(db)
            }
            checkedDatabase = database
        }
    }
    
    public func cachedPrices(
        assetIDs: [String],
        buckets: Set<Int64>,
        preferredGranularity: Int,
        database: Database,
    ) -> [String: [Int64: String]] {
        guard !assetIDs.isEmpty, !buckets.isEmpty else {
            return [:]
        }
        let sortedBuckets = buckets.sorted()
        let bucketChunkSize = max(1, Self.sqliteBindChunkSize / 2)
        var cached: [String: [Int64: (granularity: Int, priceUSD: String)]] = [:]
        for bucketStart in stride(from: 0, to: sortedBuckets.count, by: bucketChunkSize) {
            let bucketChunk = Array(sortedBuckets[bucketStart..<min(bucketStart + bucketChunkSize, sortedBuckets.count)])
            let idChunkSize = max(1, Self.sqliteBindChunkSize - bucketChunk.count)
            for idStart in stride(from: 0, to: assetIDs.count, by: idChunkSize) {
                let idChunk = Array(assetIDs[idStart..<min(idStart + idChunkSize, assetIDs.count)])
                let query: GRDB.SQL = """
                SELECT * FROM asset_price_histories
                WHERE asset_id IN \(idChunk) AND bucket_at IN \(bucketChunk)
                """
                let rows: [AssetPriceHistory] = database.select(with: query)
                for row in rows {
                    guard let value = Decimal(string: row.priceUSD, locale: .enUSPOSIX), value > 0 else {
                        continue
                    }
                    let existing = cached[row.assetID]?[row.bucketAt]
                    if existing == nil
                        || (row.granularity == preferredGranularity && existing?.granularity != preferredGranularity)
                    {
                        cached[row.assetID, default: [:]][row.bucketAt] = (row.granularity, row.priceUSD)
                    }
                }
            }
        }
        return cached.mapValues { $0.mapValues(\.priceUSD) }
    }
    
    public func syncStates(assetIDs: [String], database: Database) -> [AssetPriceSyncState] {
        properties(keys: assetIDs.map(Self.syncStateKey(assetID:)), database: database)
            .compactMap(Self.decodeSyncState(property:))
    }
    
    public func pricesSince(
        assetIDs: [String],
        granularity: Int,
        fromBucket: Int64,
        database: Database,
    ) -> [AssetPriceHistory] {
        guard !assetIDs.isEmpty else {
            return []
        }
        var results: [AssetPriceHistory] = []
        for start in stride(from: 0, to: assetIDs.count, by: Self.sqliteBindChunkSize) {
            let chunk = Array(assetIDs[start..<min(start + Self.sqliteBindChunkSize, assetIDs.count)])
            let query: GRDB.SQL = """
            SELECT * FROM asset_price_histories
            WHERE asset_id IN \(chunk) AND granularity = \(granularity) AND bucket_at >= \(fromBucket)
            ORDER BY bucket_at ASC
            """
            let rows: [AssetPriceHistory] = database.select(with: query)
            results.append(contentsOf: rows)
        }
        return results.sorted { $0.bucketAt < $1.bucketAt }
    }
    
    public func updateSyncResult(
        assetID: String,
        database: Database,
        shouldCommit: () -> Bool,
        mutate: (AssetPriceSyncState) -> AssetPriceSyncMutation?,
    ) throws -> Bool {
        try database.writeAndReturnError { db in
            guard shouldCommit() else {
                throw CancellationError()
            }
            let key = Self.syncStateKey(assetID: assetID)
            let property = try Property.fetchOne(
                db,
                sql: "SELECT * FROM properties WHERE key = ? LIMIT 1",
                arguments: [key],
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
            for granularity in mutation.clearGranularities {
                try db.execute(
                    sql: "DELETE FROM asset_price_histories WHERE asset_id = ? AND granularity = ?",
                    arguments: [assetID, granularity],
                )
            }
            if !mutation.insertIgnoreItems.isEmpty {
                let statement = try db.cachedStatement(
                    sql: "INSERT OR IGNORE INTO asset_price_histories (asset_id, granularity, bucket_at, price_usd) VALUES (?, ?, ?, ?)"
                )
                for item in mutation.insertIgnoreItems {
                    try statement.execute(arguments: [item.assetID, item.granularity, item.bucketAt, item.priceUSD])
                }
            }
            if !mutation.upsertItems.isEmpty {
                let statement = try db.cachedStatement(
                    sql: "INSERT OR REPLACE INTO asset_price_histories (asset_id, granularity, bucket_at, price_usd) VALUES (?, ?, ?, ?)"
                )
                for item in mutation.upsertItems {
                    try statement.execute(arguments: [item.assetID, item.granularity, item.bucketAt, item.priceUSD])
                }
            }
            for (granularity, cutoff) in mutation.pruneCutoffs {
                try db.execute(
                    sql: "DELETE FROM asset_price_histories WHERE asset_id = ? AND granularity = ? AND bucket_at < ?",
                    arguments: [assetID, granularity, cutoff],
                )
            }
            let encodedState = [
                mutation.syncState.hourlySyncedTo,
                mutation.syncState.hour6SyncedTo,
                mutation.syncState.dailySyncedTo,
                mutation.syncState.weeklySyncedTo,
                mutation.syncState.allSyncedTo,
                mutation.syncState.allSyncedFrom,
            ].map(String.init).joined(separator: ",")
            try Property(key: key, value: encodedState, updatedAt: Date().toUTCString()).save(db)
            return true
        }
    }
    
    private func properties(keys: [String], database: Database) -> [Property] {
        var results: [Property] = []
        for start in stride(from: 0, to: keys.count, by: Self.sqliteBindChunkSize) {
            let chunk = Array(keys[start..<min(start + Self.sqliteBindChunkSize, keys.count)])
            let query: GRDB.SQL = "SELECT * FROM properties WHERE key IN \(chunk)"
            let properties: [Property] = database.select(with: query)
            results.append(contentsOf: properties)
        }
        return results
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
