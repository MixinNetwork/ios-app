import GRDB
import MixinClient

extension UserDatabaseExecutor {
    
    func primaryDepositEntry(chainID: String) async throws(DatabaseFailure) -> DepositEntry? {
        try await read { db in
            try DepositEntry.fetchOne(
                db,
                sql: "SELECT * FROM deposit_entries WHERE chain_id = ? AND is_primary = 1 LIMIT 1",
                arguments: [chainID],
            )
        }
    }
    
    func compactEntries(chainID: String?) async throws(DatabaseFailure) -> [CompactDepositEntry] {
        try await read { db in
            if let chainID {
                try CompactDepositEntry.fetchAll(
                    db,
                    sql: "SELECT destination, tag FROM deposit_entries WHERE chain_id = ?",
                    arguments: [chainID],
                )
            } else {
                try CompactDepositEntry.fetchAll(db, sql: "SELECT destination, tag FROM deposit_entries")
            }
        }
    }
    
    func replaceDepositEntries(
        _ entries: [DepositEntry],
        chainID: String,
    ) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(sql: "DELETE FROM deposit_entries WHERE chain_id = ?", arguments: [chainID])
            for entry in entries {
                try entry.save(db)
            }
        }
    }
    
}
