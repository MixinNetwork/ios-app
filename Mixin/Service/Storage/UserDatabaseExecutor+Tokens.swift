import Foundation
import GRDB
import MixinClient

extension UserStore.Tokens {
    
    static let visibilityDidChangeNotification = Notification.Name("one.mixin.service.TokenExtraDAO.TokenVisibilityDidChange")
    
    static func assetID(kernelAssetID: String, db: Database) throws -> String? {
        try String.fetchOne(
            db,
            sql: "SELECT asset_id FROM tokens WHERE kernel_asset_id = ?",
            arguments: [kernelAssetID],
        )
    }
    
    static func insertOrUpdateBalance(extra: TokenExtra, db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO tokens_extra (asset_id, kernel_asset_id, hidden, balance, updated_at)
                VALUES (?, ?, 0, ?, ?)
                ON CONFLICT(asset_id) DO UPDATE SET balance = excluded.balance, updated_at = excluded.updated_at
                """,
            arguments: [extra.assetID, extra.kernelAssetID, extra.balance, extra.updatedAt],
        )
    }
    
}

extension UserDatabaseExecutor {
    
    func greatestBalanceToken(assetIDs: Set<String>) async throws(DatabaseFailure) -> MixinTokenItem? {
        try await read { db in
            var query = SQL(sql: MixinTokenItem.itemSQL + " WHERE IFNULL(t.primitive_asset_id, '') = '' AND te.balance > 0")
            if !assetIDs.isEmpty {
                query.append(literal: " AND t.asset_id IN \(assetIDs)")
            }
            query.append(sql: " ORDER BY CAST(te.balance AS REAL) DESC LIMIT 1")
            return try MixinTokenItem.fetchOne(db, SQLRequest<MixinTokenItem>(literal: query))
        }
    }
    
    func assetID(kernelAssetID: String) async throws(DatabaseFailure) -> String? {
        try await read { db in
            try UserStore.Tokens.assetID(kernelAssetID: kernelAssetID, db: db)
        }
    }
    
    func tokenItem(assetID: String) async throws(DatabaseFailure) -> MixinTokenItem? {
        try await read { db in
            try MixinTokenItem.fetchOne(db, sql: MixinTokenItem.itemSQL + " WHERE t.asset_id = ?", arguments: [assetID])
        }
    }
    
    func tokenItem(kernelAssetID: String) async throws(DatabaseFailure) -> MixinTokenItem? {
        try await read { db in
            try MixinTokenItem.fetchOne(db, sql: MixinTokenItem.itemSQL + " WHERE t.kernel_asset_id = ?", arguments: [kernelAssetID])
        }
    }
    
    func tokenItem(chainID: String, assetKey: String) async throws(DatabaseFailure) -> MixinTokenItem? {
        try await read { db in
            try MixinTokenItem.fetchOne(
                db,
                sql: MixinTokenItem.itemSQL + " WHERE t.chain_id = ? AND t.asset_key = ? COLLATE NOCASE",
                arguments: [chainID, assetKey],
            )
        }
    }
    
    func tokens(with ids: some Collection<String> & Sendable) async throws(DatabaseFailure) -> [MixinToken] {
        try await read { db in
            try MixinToken.fetchAll(db, SQLRequest<MixinToken>(literal: "SELECT * FROM tokens WHERE asset_id IN \(ids)"))
        }
    }
    
    func tokenItems(with ids: some Collection<String> & Sendable) async throws(DatabaseFailure) -> [MixinTokenItem] {
        try await read { db in
            let query = SQL(sql: MixinTokenItem.itemSQL) + " WHERE t.asset_id IN \(ids)"
            return try MixinTokenItem.fetchAll(db, SQLRequest<MixinTokenItem>(literal: query))
        }
    }
    
    func missingAssetIDs(in ids: Set<String>) async throws(DatabaseFailure) -> Set<String> {
        try await read { db in
            let saved = try String.fetchSet(db, SQLRequest<String>(literal: "SELECT asset_id FROM tokens WHERE asset_id IN \(ids)"))
            return ids.subtracting(saved)
        }
    }
    
    func tokenItems(
        hidden: Bool?,
        includesZeroBalanceItems: Bool,
        limit: Int?,
    ) async throws(DatabaseFailure) -> [MixinTokenItem] {
        try await read { db in
            var query = SQL(sql: MixinTokenItem.itemSQL + " WHERE IFNULL(t.primitive_asset_id, '') = ''")
            if let hidden {
                query.append(literal: " AND IFNULL(te.hidden, FALSE) = \(hidden)")
            }
            if !includesZeroBalanceItems {
                query.append(sql: " AND te.balance > 0")
            }
            query.append(sql: " ORDER BY " + MixinTokenItem.ordering)
            if let limit {
                query.append(literal: " LIMIT \(limit)")
            }
            return try MixinTokenItem.fetchAll(db, SQLRequest<MixinTokenItem>(literal: query))
        }
    }
    
    func searchTokens(
        keyword: String,
        includesZeroBalanceItems: Bool,
        sorting: Bool,
        limit: Int?,
    ) async throws(DatabaseFailure) -> [MixinTokenItem] {
        try await read { db in
            var sql = MixinTokenItem.itemSQL + " WHERE IFNULL(t.primitive_asset_id, '') = '' AND (t.name LIKE :keyword OR t.symbol LIKE :keyword)"
            if !includesZeroBalanceItems {
                sql += " AND te.balance > 0"
            }
            if sorting {
                sql += " ORDER BY CASE WHEN t.symbol LIKE :keyword THEN 1 ELSE 0 END DESC, " + MixinTokenItem.ordering
            }
            return try MixinTokenItem.fetchAll(
                db,
                sql: sql + " LIMIT :limit",
                arguments: ["keyword": "%\(keyword)%", "limit": limit ?? -1],
            )
        }
    }
    
    func usdPrice(assetID: String) async throws(DatabaseFailure) -> Decimal? {
        try await read { db in
            try Decimal.fetchOne(db, sql: "SELECT price_usd FROM tokens WHERE asset_id = ?", arguments: [assetID])
        }
    }
    
    func walletDigest() async throws(DatabaseFailure) -> WalletDigest {
        try await read { db in
            let tokens = try TokenDigest.fetchAll(db, sql: """
                SELECT t.asset_id, t.symbol, t.name, t.icon_url, t.price_usd, te.balance
                FROM tokens t JOIN tokens_extra te ON t.asset_id = te.asset_id
                WHERE IFNULL(t.primitive_asset_id, '') = '' AND IFNULL(te.hidden, FALSE) IS FALSE
                    AND CAST(t.price_usd * te.balance AS REAL) > 0
                ORDER BY t.price_usd * te.balance DESC
                """)
            let chainIDs = try String.fetchSet(db, sql: "SELECT chain_id FROM chains")
            return WalletDigest(
                wallet: .privacy,
                tokens: tokens,
                supportedChainIDs: chainIDs,
                hasLegacyAddress: false,
            )
        }
    }
    
    func visibleUSDBalance() async throws(DatabaseFailure) -> Decimal {
        try await read { db in
            try Decimal.fetchOne(db, sql: """
                SELECT SUM(te.balance * t.price_usd)
                FROM tokens t JOIN tokens_extra te ON t.asset_id = te.asset_id
                WHERE IFNULL(t.primitive_asset_id, '') = '' AND NOT IFNULL(te.hidden, FALSE)
                """) ?? 0
        }
    }
    
    func setTokenHidden(_ extra: TokenExtra) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(
                sql: """
                    INSERT INTO tokens_extra(asset_id, kernel_asset_id, hidden, balance, updated_at)
                    VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(asset_id) DO UPDATE SET hidden = excluded.hidden, updated_at = excluded.updated_at
                    """,
                arguments: [extra.assetID, extra.kernelAssetID, extra.isHidden, extra.balance, extra.updatedAt],
            )
        }
        await MainActor.run {
            NotificationCenter.default.post(name: UserStore.Tokens.visibilityDidChangeNotification, object: nil)
        }
    }
    
}

extension UserDatabaseExecutor {
    
    func tokenItems(for tokens: [MixinToken]) async throws(DatabaseFailure) -> [MixinTokenItem] {
        let assetIDs = Set(tokens.map(\.assetID))
        let chainIDs = Set(tokens.map(\.chainID))
        return try await read { db in
            let chainQuery: SQL = "SELECT * FROM chains WHERE chain_id IN \(chainIDs)"
            let extraQuery: SQL = "SELECT * FROM tokens_extra WHERE asset_id IN \(assetIDs)"
            let chains = try Chain.fetchAll(db, SQLRequest<Chain>(literal: chainQuery))
            let extras = try TokenExtra.fetchAll(db, SQLRequest<TokenExtra>(literal: extraQuery))
            let chainMap = Dictionary(uniqueKeysWithValues: chains.map { ($0.chainID, $0) })
            let extraMap = Dictionary(uniqueKeysWithValues: extras.map { ($0.assetID, $0) })
            return tokens.map { token in
                let extra = extraMap[token.assetID]
                return MixinTokenItem(
                    token: token,
                    balance: extra?.balance ?? "0",
                    isHidden: extra?.isHidden ?? false,
                    chain: chainMap[token.chainID],
                )
            }
        }
    }
    
}
