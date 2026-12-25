import Foundation
import GRDB

public final class PrivacyBalanceHistoryDAO: UserDatabaseDAO {
    
    public struct DeltaKey: Hashable {
        
        public let kernelAssetID: String
        public let bucketHour: Int64
        
        public init(kernelAssetID: String, bucketHour: Int64) {
            self.kernelAssetID = kernelAssetID
            self.bucketHour = bucketHour
        }
        
    }
    
    public enum ReplaceAssetDeltasResult: Equatable {
        case aborted
        case unchanged
        case updated
    }
    
    public static let shared = PrivacyBalanceHistoryDAO()
    
    private static let syncStateKeyPrefix = "privacy_balance_sync_state:"
    private static let historyVersionKey = "privacy_balance_history_version"
    private static let historyVersion = "2"
    
    public func needsHistoryVersionReset(database: Database) -> Bool {
        let version: String? = database.select(
            with: "SELECT value FROM properties WHERE key = ? LIMIT 1",
            arguments: [Self.historyVersionKey],
        )
        return version != Self.historyVersion
    }
    
    public func ensureHistoryVersion(
        database: Database,
        shouldCommit: () -> Bool,
    ) throws -> Bool {
        if !needsHistoryVersionReset(database: database) {
            return shouldCommit()
        }
        return try database.writeAndReturnError { db in
            guard shouldCommit() else {
                return false
            }
            if try Property.fetchOne(db, key: Self.historyVersionKey)?.value == Self.historyVersion {
                return true
            }
            try db.execute(sql: "DELETE FROM privacy_balance_hourly_deltas")
            try db.execute(
                sql: "DELETE FROM properties WHERE key GLOB ?",
                arguments: [Self.syncStateKeyPrefix + "*"],
            )
            try Property(
                key: Self.historyVersionKey,
                value: Self.historyVersion,
                updatedAt: Date().toUTCString(),
            ).save(db)
            return true
        }
    }
    
    public func syncState(userID: String, database: Database) -> PrivacyBalanceSyncState? {
        let key = Self.syncStateKey(userID: userID)
        let raw: String? = database.select(with: "SELECT value FROM properties WHERE key = ? LIMIT 1", arguments: [key])
        guard let raw else {
            return nil
        }
        return Self.decodeSyncState(userID: userID, raw: raw)
    }
    
    public func allDeltas(database: Database) -> [PrivacyBalanceHourlyDelta] {
        database.select(with: "SELECT * FROM privacy_balance_hourly_deltas ORDER BY bucket_hour ASC")
    }
    
    public func clearAll() {
        db.write { db in
            try db.execute(sql: "DELETE FROM privacy_balance_hourly_deltas")
            try db.execute(
                sql: "DELETE FROM properties WHERE key GLOB ?",
                arguments: [Self.syncStateKeyPrefix + "*"],
            )
        }
    }
    
    public func clearAll(database: Database, shouldCommit: () -> Bool) throws -> Bool {
        try database.writeAndReturnError { db in
            guard shouldCommit() else {
                return false
            }
            try db.execute(sql: "DELETE FROM privacy_balance_hourly_deltas")
            try db.execute(
                sql: "DELETE FROM properties WHERE key GLOB ?",
                arguments: [Self.syncStateKeyPrefix + "*"],
            )
            return true
        }
    }
    
    public func applyPageDeltas(
        pageDeltas: [DeltaKey: Decimal],
        expectedLastSequence: Int64,
        state: PrivacyBalanceSyncState,
        database: Database,
        shouldCommit: () -> Bool,
    ) throws -> Bool {
        try database.writeAndReturnError { db in
            guard shouldCommit() else {
                return false
            }
            let key = Self.syncStateKey(userID: state.userID)
            let stored = try Property.fetchOne(db, key: key)
                .flatMap { Self.decodeSyncState(userID: state.userID, raw: $0.value) }
            let currentLastSequence = stored?.lastSequence ?? -1
            guard currentLastSequence == expectedLastSequence,
                  state.lastSequence >= currentLastSequence
            else {
                return false
            }
            if stored == nil {
                try db.execute(sql: "DELETE FROM privacy_balance_hourly_deltas")
            }
            if !pageDeltas.isEmpty {
                guard state.lastSequence > currentLastSequence else {
                    return false
                }
                try Self.merge(pageDeltas, db: db)
            }
            try Self.saveSyncState(state, db: db)
            return true
        }
    }
    
    public func replaceAssetDeltas(
        kernelAssetID: String,
        deltas: [DeltaKey: Decimal],
        syncedToHour: Int64,
        userID: String,
        expectedLastSequence: Int64,
        database: Database,
        shouldCommit: () -> Bool,
    ) throws -> ReplaceAssetDeltasResult {
        try database.writeAndReturnError { db in
            guard shouldCommit() else {
                return .aborted
            }
            let key = Self.syncStateKey(userID: userID)
            guard let property = try Property.fetchOne(db, key: key),
                  let current = Self.decodeSyncState(userID: userID, raw: property.value),
                  current.lastSequence == expectedLastSequence
            else {
                return .aborted
            }
            let existingRows = try PrivacyBalanceHourlyDelta.fetchAll(
                db,
                sql: "SELECT * FROM privacy_balance_hourly_deltas WHERE kernel_asset_id = ?",
                arguments: [kernelAssetID],
            )
            var existingByBucket: [Int64: Decimal] = [:]
            for row in existingRows {
                if let amount = Decimal(string: row.deltaAmount, locale: .enUSPOSIX), amount != 0 {
                    existingByBucket[row.bucketHour] = amount
                }
            }
            var targetByBucket: [Int64: Decimal] = [:]
            for (deltaKey, delta) in deltas where deltaKey.kernelAssetID == kernelAssetID && delta != 0 {
                targetByBucket[deltaKey.bucketHour, default: 0] += delta
            }
            targetByBucket = targetByBucket.filter { $0.value != 0 }
            
            let nextSyncedToHour = max(current.syncedToHour, syncedToHour)
            if existingByBucket == targetByBucket {
                if nextSyncedToHour != current.syncedToHour {
                    let updated = PrivacyBalanceSyncState(
                        userID: userID,
                        lastSequence: current.lastSequence,
                        anchorHour: current.anchorHour,
                        syncedToHour: nextSyncedToHour,
                        lastPrunedAt: current.lastPrunedAt,
                        completed: current.completed,
                    )
                    try Self.saveSyncState(updated, db: db)
                }
                return .unchanged
            }
            try db.execute(
                sql: "DELETE FROM privacy_balance_hourly_deltas WHERE kernel_asset_id = ?",
                arguments: [kernelAssetID],
            )
            let insert = try db.cachedStatement(
                sql: "INSERT INTO privacy_balance_hourly_deltas (kernel_asset_id, bucket_hour, delta_amount) VALUES (?, ?, ?)"
            )
            for (bucketHour, amount) in targetByBucket.sorted(by: { $0.key < $1.key }) {
                let value = WalletBalanceCalculator.plainDecimalString(amount)
                try insert.execute(arguments: [kernelAssetID, bucketHour, value])
            }
            let updated = PrivacyBalanceSyncState(
                userID: userID,
                lastSequence: current.lastSequence,
                anchorHour: current.anchorHour,
                syncedToHour: nextSyncedToHour,
                lastPrunedAt: current.lastPrunedAt,
                completed: current.completed,
            )
            try Self.saveSyncState(updated, db: db)
            return .updated
        }
    }
    
    private static func merge(
        _ deltas: [DeltaKey: Decimal],
        db: GRDB.Database,
    ) throws {
        let lookup = try db.cachedStatement(
            sql: "SELECT delta_amount FROM privacy_balance_hourly_deltas WHERE kernel_asset_id = ? AND bucket_hour = ?"
        )
        let upsert = try db.cachedStatement(
            sql: "INSERT OR REPLACE INTO privacy_balance_hourly_deltas (kernel_asset_id, bucket_hour, delta_amount) VALUES (?, ?, ?)"
        )
        let delete = try db.cachedStatement(
            sql: "DELETE FROM privacy_balance_hourly_deltas WHERE kernel_asset_id = ? AND bucket_hour = ?"
        )
        for (deltaKey, delta) in deltas where delta != 0 {
            let stored = try String.fetchOne(lookup, arguments: [deltaKey.kernelAssetID, deltaKey.bucketHour])
            let previous = stored.flatMap { Decimal(string: $0, locale: .enUSPOSIX) } ?? 0
            let amount = previous + delta
            if amount == 0 {
                try delete.execute(arguments: [deltaKey.kernelAssetID, deltaKey.bucketHour])
            } else {
                let value = WalletBalanceCalculator.plainDecimalString(amount)
                try upsert.execute(arguments: [deltaKey.kernelAssetID, deltaKey.bucketHour, value])
            }
        }
    }
    
    private static func syncStateKey(userID: String) -> String {
        "\(syncStateKeyPrefix)\(userID)"
    }
    
    private static func saveSyncState(_ state: PrivacyBalanceSyncState, db: GRDB.Database) throws {
        let completedFlag = state.completed ? 1 : 0
        let value = "\(state.lastSequence),\(state.anchorHour),\(state.syncedToHour),\(state.lastPrunedAt),\(completedFlag)"
        let property = Property(
            key: syncStateKey(userID: state.userID),
            value: value,
            updatedAt: Date().toUTCString(),
        )
        try property.save(db)
    }
    
    private static func decodeSyncState(userID: String, raw: String) -> PrivacyBalanceSyncState? {
        let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
        guard
            parts.count == 5,
            let lastSequence = Int64(parts[0]),
            let anchorHour = Int64(parts[1]),
            let syncedToHour = Int64(parts[2]),
            let lastPrunedAt = Int64(parts[3])
        else {
            return nil
        }
        return PrivacyBalanceSyncState(
            userID: userID,
            lastSequence: lastSequence,
            anchorHour: anchorHour,
            syncedToHour: syncedToHour,
            lastPrunedAt: lastPrunedAt,
            completed: parts[4] == "1",
        )
    }
    
}
