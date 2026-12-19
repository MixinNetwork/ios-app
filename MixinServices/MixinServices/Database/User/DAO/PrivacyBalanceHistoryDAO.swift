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
    
    public static let shared = PrivacyBalanceHistoryDAO()
    
    private static let deltaKeyPrefix = "privacy_balance_delta:"
    private static let syncStateKeyPrefix = "privacy_balance_sync_state:"
    
    public func syncState(userID: String) -> PrivacyBalanceSyncState? {
        let key = Self.syncStateKey(userID: userID)
        let raw: String? = db.select(with: "SELECT value FROM properties WHERE key = ? LIMIT 1", arguments: [key])
        guard let raw else {
            return nil
        }
        return Self.decodeSyncState(userID: userID, raw: raw)
    }
    
    public func allDeltas(userID: String) -> [PrivacyBalanceHourlyDelta] {
        let prefix = "\(Self.deltaKeyPrefix)\(userID):"
        let rows: [Property] = db.select(
            with: "SELECT * FROM properties WHERE key GLOB ?",
            arguments: [prefix + "*"],
        )
        return rows.compactMap { row -> PrivacyBalanceHourlyDelta? in
            let parts = row.key.dropFirst(prefix.count).split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let bucketHour = Int64(parts[0]) else {
                return nil
            }
            return PrivacyBalanceHourlyDelta(
                kernelAssetID: String(parts[1]),
                bucketHour: bucketHour,
                deltaAmount: row.value,
            )
        }.sorted { $0.bucketHour < $1.bucketHour }
    }
    
    public func clearAll() {
        db.write { db in
            try db.execute(
                sql: "DELETE FROM properties WHERE key GLOB ? OR key GLOB ?",
                arguments: [Self.deltaKeyPrefix + "*", Self.syncStateKeyPrefix + "*"],
            )
        }
    }
    
    public func applyPageDeltas(
        pageDeltas: [DeltaKey: Decimal],
        expectedLastSequence: Int64,
        state: PrivacyBalanceSyncState,
    ) throws -> Bool {
        try db.writeAndReturnError { db in
            let key = Self.syncStateKey(userID: state.userID)
            let stored = try Property.fetchOne(db, key: key)
                .flatMap { Self.decodeSyncState(userID: state.userID, raw: $0.value) }
            let currentLastSequence = stored?.lastSequence ?? -1
            guard currentLastSequence == expectedLastSequence,
                  state.lastSequence >= currentLastSequence
            else {
                return false
            }
            if !pageDeltas.isEmpty {
                guard state.lastSequence > currentLastSequence else {
                    return false
                }
                try Self.merge(pageDeltas, userID: state.userID, db: db)
            }
            try Self.saveSyncState(state, db: db)
            return true
        }
    }
    
    public func applyReconcileDeltas(
        diffs: [String: Decimal],
        bucketHour: Int64,
        userID: String,
        expectedLastSequence: Int64,
    ) throws -> Bool {
        try db.writeAndReturnError { db in
            let key = Self.syncStateKey(userID: userID)
            guard let property = try Property.fetchOne(db, key: key),
                  let current = Self.decodeSyncState(userID: userID, raw: property.value),
                  current.lastSequence == expectedLastSequence
            else {
                return false
            }
            let deltas = Dictionary(uniqueKeysWithValues: diffs.map { kernelAssetID, diff in
                (DeltaKey(kernelAssetID: kernelAssetID, bucketHour: bucketHour), diff)
            })
            try Self.merge(deltas, userID: userID, db: db)
            let updated = PrivacyBalanceSyncState(
                userID: userID,
                lastSequence: current.lastSequence,
                anchorHour: current.anchorHour,
                syncedToHour: bucketHour,
                lastPrunedAt: current.lastPrunedAt,
                completed: current.completed,
            )
            try Self.saveSyncState(updated, db: db)
            return true
        }
    }
    
    private static func merge(
        _ deltas: [DeltaKey: Decimal],
        userID: String,
        db: GRDB.Database,
    ) throws {
        let lookup = try db.cachedStatement(sql: "SELECT value FROM properties WHERE key = ?")
        let updatedAt = Date().toUTCString()
        for (deltaKey, delta) in deltas where delta != 0 {
            let key = "\(deltaKeyPrefix)\(userID):\(deltaKey.bucketHour):\(deltaKey.kernelAssetID)"
            let stored = try String.fetchOne(lookup, arguments: [key])
            let previous = stored.flatMap { Decimal(string: $0, locale: .enUSPOSIX) } ?? 0
            let amount = previous + delta
            if amount == 0 {
                try Property.deleteOne(db, key: key)
            } else {
                let value = WalletBalanceCalculator.plainDecimalString(amount)
                try Property(key: key, value: value, updatedAt: updatedAt).save(db)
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
