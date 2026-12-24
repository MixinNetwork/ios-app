import Foundation
import GRDB

private enum LegacyWalletSQL {
    
    static let assetItem = """
        SELECT a.asset_id, a.type, a.symbol, a.name, a.icon_url, a.balance,
            a.destination, a.tag, a.price_btc, a.price_usd, a.change_usd,
            a.chain_id, a.confirmations, a.asset_key, a.reserve,
            a.deposit_entries, a.withdrawal_memo_possibility,
            c.chain_id AS chainId, c.name AS chainName, c.symbol AS chainSymbol,
            c.icon_url AS chainIconUrl, c.threshold AS chainThreshold
        FROM assets a
            LEFT JOIN chains c ON a.chain_id = c.chain_id
    """
    
}

extension UserDatabaseExecutor {
    
    public func legacyAssetItem(id: String) async throws(DatabaseFailure) -> AssetItem? {
        try await read { db in
            try AssetItem.fetchOne(
                db,
                sql: LegacyWalletSQL.assetItem + " WHERE a.asset_id = ?",
                arguments: [id],
            )
        }
    }
    
    public func legacyAssetItems() async throws(DatabaseFailure) -> [AssetItem] {
        try await read { db in
            try AssetItem.fetchAll(
                db,
                sql: LegacyWalletSQL.assetItem + " ORDER BY a.balance * a.price_usd DESC, CAST(a.balance AS REAL) DESC, CAST(a.price_usd AS REAL) DESC, a.name ASC",
            )
        }
    }
    
    public func saveLegacyAssets(_ assets: [Asset]) async throws(DatabaseFailure) {
        try await write { db in
            for asset in assets {
                try asset.save(db)
            }
        }
    }
    
    public func legacySnapshotItem(id: String) async throws(DatabaseFailure) -> SnapshotItem? {
        try await read { db in
            try SnapshotItem.fetchOne(
                db,
                sql: """
                    SELECT s.snapshot_id, s.type, s.asset_id, s.amount,
                        s.opponent_id, s.transaction_hash, s.sender, s.receiver,
                        s.memo, s.confirmations, s.trace_id, s.created_at, a.symbol,
                        u.user_id, u.full_name, u.avatar_url, u.identity_number,
                        s.snapshot_hash, s.opening_balance, s.closing_balance
                    FROM snapshots s
                        LEFT JOIN assets a ON s.asset_id = a.asset_id
                        LEFT JOIN users u ON s.opponent_id = u.user_id
                    WHERE s.snapshot_id = ?
                """,
                arguments: [id],
            )
        }
    }
    
    public func legacySnapshotItem(traceID: String) async throws(DatabaseFailure) -> SnapshotItem? {
        try await read { db in
            try SnapshotItem.fetchOne(
                db,
                sql: """
                    SELECT s.snapshot_id, s.type, s.asset_id, s.amount,
                        s.opponent_id, s.transaction_hash, s.sender, s.receiver,
                        s.memo, s.confirmations, s.trace_id, s.created_at, a.symbol,
                        u.user_id, u.full_name, u.avatar_url, u.identity_number,
                        s.snapshot_hash, s.opening_balance, s.closing_balance
                    FROM snapshots s
                        LEFT JOIN assets a ON s.asset_id = a.asset_id
                        LEFT JOIN users u ON s.opponent_id = u.user_id
                    WHERE s.trace_id = ?
                """,
                arguments: [traceID],
            )
        }
    }
    
    public func saveLegacySnapshot(_ snapshot: Snapshot) async throws(DatabaseFailure) {
        try await write { db in
            try snapshot.save(db)
        }
    }
    
    public func saveLegacySnapshots(_ snapshots: [Snapshot]) async throws(DatabaseFailure) {
        try await write { db in
            for snapshot in snapshots {
                try snapshot.save(db)
            }
        }
    }
    
}
