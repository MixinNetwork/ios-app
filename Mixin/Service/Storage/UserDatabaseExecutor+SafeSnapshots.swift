import Foundation
import GRDB
import MixinClient

private let snapshotItemSQL = """
    SELECT s.*,
        t.symbol AS token_symbol,
        t.price_usd AS token_price_usd,
        t.confirmations AS token_confirmations,
        NULLIF(s.opponent_id, '') AS opponent_user_id,
        u.full_name AS opponent_fullname,
        u.avatar_url AS opponent_avatar_url,
        ii.content_type AS inscription_content_type,
        ii.content_url AS inscription_content_url,
        ic.icon_url AS inscription_collection_icon
    FROM safe_snapshots s
        LEFT JOIN tokens t ON s.asset_id = t.asset_id
        LEFT JOIN users u ON s.opponent_id = u.user_id
        LEFT JOIN inscription_items ii ON s.inscription_hash = ii.inscription_hash
        LEFT JOIN inscription_collections ic ON ii.collection_hash = ic.collection_hash
    """

extension UserDatabaseExecutor {
    
    func recentSnapshots(
        assetID: String?,
        pending: Bool?,
        limit: Int?,
    ) async throws(DatabaseFailure) -> [SafeSnapshotItem] {
        return try await read { db in
            var query = SQL(sql: snapshotItemSQL)
            var conditions: [SQL] = []
            if let assetID {
                conditions.append("s.asset_id = \(assetID)")
            }
            if let pending {
                conditions.append(pending ? "s.type = 'pending'" : "s.type IN ('snapshot', 'transaction', 'withdrawal')")
            }
            if !conditions.isEmpty {
                query.append(literal: " WHERE \(conditions.joined(operator: .and))")
            }
            query.append(sql: " ORDER BY s.created_at DESC")
            if let limit {
                query.append(literal: " LIMIT \(limit)")
            }
            return try SafeSnapshotItem.fetchAll(db, SQLRequest<SafeSnapshotItem>(literal: query))
        }
    }
    
    func saveSnapshotPage(_ snapshots: [SafeSnapshot]) async throws(DatabaseFailure) {
        guard let offset = snapshots.last?.createdAt else {
            return
        }
        try await write { db in
            for snapshot in snapshots {
                try snapshot.save(db)
            }
            try UserStore.Properties.set(offset, forKey: .snapshotOffset, in: db)
        }
        await MainActor.run {
            NotificationCenter.default.post(
                name: UserStore.SafeSnapshots.didSaveNotification,
                object: self,
                userInfo: [UserStore.SafeSnapshots.snapshotsUserInfoKey: snapshots],
            )
        }
    }
    
}

extension UserDatabaseExecutor {
    
    func pendingSnapshots() async throws(DatabaseFailure) -> [SafeSnapshot] {
        try await read { db in
            try SafeSnapshot.fetchAll(
                db,
                sql: "SELECT * FROM safe_snapshots WHERE type = 'pending' ORDER BY created_at DESC",
            )
        }
    }
    
    func pendingSnapshots(
        from deposits: [SafePendingDeposit],
        token: MixinToken?,
        userID: String,
    ) async throws(DatabaseFailure) -> [SafeSnapshot] {
        let entries = try await compactEntries(chainID: token?.chainID)
        let myDeposits = DepositFilter.myDeposits(from: deposits, entries: entries)
        return myDeposits.compactMap { deposit in
            if let token, token.assetID != deposit.assetID {
                return nil
            }
            return SafeSnapshot(pendingDeposit: deposit, userID: userID)
        }
    }
    
    func replaceSnapshots(
        pendingFor assetID: String?,
        with snapshots: [SafeSnapshot],
    ) async throws(DatabaseFailure) {
        let changed = try await write { db in
            if let assetID {
                try db.execute(
                    sql: "DELETE FROM safe_snapshots WHERE type = 'pending' AND asset_id = ?",
                    arguments: [assetID],
                )
            } else {
                try db.execute(sql: "DELETE FROM safe_snapshots WHERE type = 'pending'")
            }
            let deleted = db.changesCount > 0
            for snapshot in snapshots {
                try snapshot.save(db)
            }
            return deleted || !snapshots.isEmpty
        }
        if changed {
            await MainActor.run {
                NotificationCenter.default.post(
                    name: UserStore.SafeSnapshots.didSaveNotification,
                    object: self,
                    userInfo: [UserStore.SafeSnapshots.snapshotsUserInfoKey: snapshots],
                )
            }
        }
    }
    
}

extension UserDatabaseExecutor {
    
    func snapshotItem(
        id: String,
    ) async throws(DatabaseFailure) -> SafeSnapshotItem? {
        try await read { db in
            try SafeSnapshotItem.fetchOne(db, sql: snapshotItemSQL + " WHERE s.snapshot_id = ?", arguments: [id])
        }
    }
    
    func snapshotHistory(
        offset: SafeSnapshot.Offset?,
        type: SafeSnapshot.DisplayType?,
        assetIDs: [String],
        userIDs: [String],
        addresses: [Address],
        startDate: String?,
        endDate: String?,
        order: SafeSnapshot.Order,
        limit: Int,
    ) async throws(DatabaseFailure) -> [SafeSnapshotItem] {
        let addressFilters = addresses.map { address in
            (
                chainID: address.chainId,
                fullRepresentation: Address.fullRepresentation(destination: address.destination, tag: address.tag),
            )
        }
        return try await read { db in
            var query = SQL(sql: snapshotItemSQL + "\n")
            
            var conditions: [SQL] = []
            
            if let type = type {
                switch type {
                case .deposit:
                    conditions.append("s.deposit IS NOT NULL")
                case .withdrawal:
                    conditions.append("s.withdrawal IS NOT NULL")
                case .transfer:
                    conditions.append("s.deposit IS NULL")
                    conditions.append("s.withdrawal IS NULL")
                case .pending:
                    conditions.append("s.type = \(SafeSnapshot.SnapshotType.pending.rawValue)")
                }
            }
            
            if !assetIDs.isEmpty {
                conditions.append("s.asset_id IN \(assetIDs)")
            }
            
            var recipientConditions: [SQL] = []
            if !userIDs.isEmpty {
                recipientConditions.append("s.opponent_id IN \(userIDs)")
            }
            for address in addressFilters {
                let keyword = "%\"\(address.fullRepresentation.sqlEscaped)\"%"
                let condition: SQL = "(t.chain_id = \(address.chainID) OR t.chain_id IS NULL) AND (s.deposit LIKE \(keyword) ESCAPE '/' OR s.withdrawal LIKE \(keyword) ESCAPE '/')"
                recipientConditions.append(condition)
            }
            if !recipientConditions.isEmpty {
                conditions.append("\(recipientConditions.joined(operator: .or))")
            }
            
            if let startDate = startDate {
                conditions.append("s.created_at >= \(startDate)")
            }
            if let endDate = endDate {
                conditions.append("s.created_at <= \(endDate)")
            }
            
            if let offset {
                switch (order, offset) {
                case let (.oldest, .after(offset, _, includesOffset)), let (.newest, .before(offset, _, includesOffset)):
                    if includesOffset {
                        conditions.append("s.created_at >= \(offset.createdAt)")
                    } else {
                        conditions.append("s.created_at > \(offset.createdAt)")
                    }
                case let (.oldest, .before(offset, _, includesOffset)), let (.newest, .after(offset, _, includesOffset)):
                    if includesOffset {
                        conditions.append("s.created_at <= \(offset.createdAt)")
                    } else {
                        conditions.append("s.created_at < \(offset.createdAt)")
                    }
                case let (.mostValuable, .after(offset, tokenUSDPrice, includesOffset)):
                    let candidate: SQL = "(ABS(CAST(s.amount AS REAL) * IFNULL(CAST(t.price_usd AS REAL), 0)), ABS(CAST(s.amount AS REAL)), s.created_at)"
                    let offset: SQL = "(ABS(CAST(\(offset.decimalAmount * (tokenUSDPrice ?? 0)) AS REAL)), ABS(CAST(\(offset.amount) AS REAL)), \(offset.createdAt))"
                    if includesOffset {
                        conditions.append("\(candidate) <= \(offset)")
                    } else {
                        conditions.append("\(candidate) < \(offset)")
                    }
                case let (.mostValuable, .before(offset, tokenUSDPrice, includesOffset)):
                    let candidate: SQL = "(ABS(CAST(s.amount AS REAL) * IFNULL(CAST(t.price_usd AS REAL), 0)), ABS(CAST(s.amount AS REAL)), s.created_at)"
                    let offset: SQL = "(ABS(CAST(\(offset.decimalAmount * (tokenUSDPrice ?? 0)) AS REAL)), ABS(CAST(\(offset.amount) AS REAL)), \(offset.createdAt))"
                    if includesOffset {
                        conditions.append("\(candidate) >= \(offset)")
                    } else {
                        conditions.append("\(candidate) > \(offset)")
                    }
                case let (.biggestAmount, .after(offset, _, includesOffset)):
                    let candidate: SQL = "(ABS(CAST(s.amount AS REAL)), s.created_at)"
                    let offset: SQL = "(ABS(CAST(\(offset.amount) AS REAL)), \(offset.createdAt))"
                    if includesOffset {
                        conditions.append("\(candidate) <= \(offset)")
                    } else {
                        conditions.append("\(candidate) < \(offset)")
                    }
                case let (.biggestAmount, .before(offset, _, includesOffset)):
                    let candidate: SQL = "(ABS(CAST(s.amount AS REAL)), s.created_at)"
                    let offset: SQL = "(ABS(CAST(\(offset.amount) AS REAL)), \(offset.createdAt))"
                    if includesOffset {
                        conditions.append("\(candidate) >= \(offset)")
                    } else {
                        conditions.append("\(candidate) > \(offset)")
                    }
                }
            }
            if !conditions.isEmpty {
                query.append(literal: "WHERE \(conditions.joined(operator: .and))\n")
            }
            
            let reverseResults: Bool
            switch (order, offset) {
            case (.newest, .after), (.newest, .none):
                query.append(sql: "ORDER BY s.created_at DESC")
                reverseResults = false
            case (.newest, .before):
                query.append(sql: "ORDER BY s.created_at ASC")
                reverseResults = true
            case (.oldest, .after), (.oldest, .none):
                query.append(sql: "ORDER BY s.created_at ASC")
                reverseResults = false
            case (.oldest, .before):
                query.append(sql: "ORDER BY s.created_at DESC")
                reverseResults = true
            case (.mostValuable, .after), (.mostValuable, .none):
                query.append(sql: "ORDER BY ABS(s.amount * t.price_usd) DESC, ABS(s.amount) DESC, s.created_at DESC")
                reverseResults = false
            case (.mostValuable, .before):
                query.append(sql: "ORDER BY ABS(s.amount * t.price_usd) ASC, ABS(s.amount) ASC, s.created_at ASC")
                reverseResults = true
            case (.biggestAmount, .after), (.biggestAmount, .none):
                query.append(sql: "ORDER BY ABS(CAST(s.amount AS REAL)) DESC, s.created_at DESC")
                reverseResults = false
            case (.biggestAmount, .before):
                query.append(sql: "ORDER BY ABS(CAST(s.amount AS REAL)) ASC, s.created_at ASC")
                reverseResults = true
            }
            
            query.append(literal: "\nLIMIT \(limit)")
            
            let results = try SafeSnapshotItem.fetchAll(db, SQLRequest<SafeSnapshotItem>(literal: query))
            if reverseResults {
                return results.reversed()
            } else {
                return results
            }
        }
    }
    
}
