import Foundation
import GRDB

public final class TokenDAO: UserDatabaseDAO {
    
    public enum UserInfoKey {
        public static let assetId = "aid"
    }
    
    private enum SQL {
        
        static let selector = """
            SELECT t.asset_id, t.kernel_asset_id, t.symbol, t.name, t.icon_url, t.price_btc, t.price_usd,
                t.chain_id, t.change_usd, t.change_btc, t.dust, t.confirmations, t.asset_key, t.precision,
                t.collection_hash, t.primitive_asset_id, c.icon_url AS chain_icon_url, c.name AS chain_name, c.symbol AS chain_symbol,
                c.threshold AS chain_threshold, c.withdrawal_memo_possibility AS chain_withdrawal_memo_possibility,
                ifnull(te.balance,'0') AS balance, ifnull(te.hidden,FALSE) AS hidden
            FROM tokens t
                LEFT JOIN chains c ON t.chain_id = c.chain_id
                LEFT JOIN tokens_extra te ON t.asset_id = te.asset_id
        """
        
        static let displayable = "ifnull(t.primitive_asset_id,'') = ''"
        static let order = "te.balance * t.price_usd DESC, cast(te.balance AS REAL) DESC, cast(t.price_usd AS REAL) DESC, t.name ASC, c.name ASC"
        static let selectWithAssetID = "\(SQL.selector) WHERE t.asset_id = ?"
        
    }
    
    public static let shared = TokenDAO()
    
    public static let tokensDidChangeNotification = NSNotification.Name("one.mixin.services.TokenDAO.TokensDidChange")
    
    public func tokenExists(assetID: String) -> Bool {
        db.recordExists(in: MixinToken.self, where: MixinToken.column(of: .assetID) == assetID)
    }
    
    public func inexistAssetIDs(in assetIDs: any Collection<String>) -> [String] {
        guard !assetIDs.isEmpty else {
            return []
        }
        let values = assetIDs.map({ "('\($0)')" }).joined(separator: ",")
        return db.select(with: """
            WITH q(id) AS (VALUES \(values))
            SELECT q.id FROM q LEFT JOIN tokens t ON q.id = t.asset_id WHERE t.asset_id IS NULL
        """)
    }
    
    public func assetID(kernelAssetID: String) -> String? {
        db.select(with: "SELECT asset_id FROM tokens WHERE kernel_asset_id = ?", arguments: [kernelAssetID])
    }
    
    public func assetID(assetKey: String) -> String? {
        db.select(with: "SELECT asset_id FROM tokens WHERE asset_key = ?", arguments: [assetKey])
    }
    
    public func chainID(assetID: String) -> String? {
        db.select(with: "SELECT chain_id FROM tokens WHERE asset_id = ?", arguments: [assetID])
    }
    
    public func symbol(assetID: String) -> String? {
        db.select(with: "SELECT symbol FROM tokens WHERE asset_id = ?", arguments: [assetID])
    }
    
    public func tokenItem(assetID: String) -> MixinTokenItem? {
        db.select(with: SQL.selectWithAssetID, arguments: [assetID])
    }
    
    public func tokenItem(kernelAssetID: String) -> MixinTokenItem? {
        let sql = "\(SQL.selector) WHERE t.kernel_asset_id = ?"
        return db.select(with: sql, arguments: [kernelAssetID])
    }
    
    public func tokenItem(chainID: String, assetKey: String) -> MixinTokenItem? {
        let sql = "\(SQL.selector) WHERE t.chain_id = ? AND t.asset_key = ? COLLATE NOCASE"
        return db.select(with: sql, arguments: [chainID, assetKey])
    }
    
    public func greatestBalanceToken(assetIDs: any Collection<String>) -> MixinTokenItem? {
        var query = GRDB.SQL(sql: "\(SQL.selector) WHERE \(SQL.displayable) AND te.balance > 0")
        if !assetIDs.isEmpty {
            query.append(literal: " AND t.asset_id IN \(assetIDs)")
        }
        query.append(sql: " ORDER BY CAST(te.balance AS REAL) DESC LIMIT 1")
        return db.select(with: query)
    }
    
    public func tokens(with ids: any Sequence<String>) -> [MixinToken] {
        let sql: GRDB.SQL = "SELECT * FROM tokens WHERE asset_id IN \(ids)"
        return db.select(with: sql)
    }
    
    public func tokenItems(with ids: any Sequence<String>) -> [MixinTokenItem] {
        var query = GRDB.SQL(sql: SQL.selector)
        query.append(literal: " WHERE t.asset_id IN \(ids)")
        return db.select(with: query)
    }
    
    public func tokens(limit: Int, after assetId: String?) -> [MixinToken] {
        var sql = "SELECT * FROM tokens"
        if let assetId {
            sql += " WHERE ROWID > IFNULL((SELECT ROWID FROM tokens WHERE asset_id = '\(assetId)'), 0)"
        }
        sql += " ORDER BY ROWID LIMIT ?"
        return db.select(with: sql, arguments: [limit])
    }
    
    public func tokensCount() -> Int {
        let count: Int? = db.select(with: "SELECT COUNT(*) FROM tokens")
        return count ?? 0
    }
    
    public func search(
        keyword: String,
        includesZeroBalanceItems: Bool,
        sorting: Bool,
        limit: Int?
    ) -> [MixinTokenItem] {
        var sql = """
        \(SQL.selector)
        WHERE \(SQL.displayable) AND (t.name LIKE :keyword OR t.symbol LIKE :keyword)
        """
        if !includesZeroBalanceItems {
            sql += " AND te.balance > 0"
        }
        if sorting {
            sql += "\nORDER BY CASE WHEN t.symbol LIKE :keyword THEN 1 ELSE 0 END DESC, \(SQL.order)"
        }
        if let limit = limit {
            sql += " LIMIT \(limit)"
        }
        return db.select(with: sql, arguments: ["keyword": "%\(keyword)%"])
    }
    
    public func allAssetIDs() -> [String] {
        db.select(with: "SELECT asset_id FROM tokens")
    }
    
    public func allTokens() -> [MixinTokenItem] {
        db.select(with: "\(SQL.selector) WHERE \(SQL.displayable) ORDER BY \(SQL.order)")
    }
    
    public func hiddenTokens() -> [MixinTokenItem] {
        db.select(with: "\(SQL.selector) WHERE \(SQL.displayable) AND ifnull(te.hidden,FALSE) IS TRUE ORDER BY \(SQL.order)")
    }
    
    public func notHiddenTokens(
        includesZeroBalanceItems: Bool,
        limit: Int?,
    ) -> [MixinTokenItem] {
        var sql = "\(SQL.selector) WHERE \(SQL.displayable) AND ifnull(te.hidden,FALSE) IS FALSE"
        if !includesZeroBalanceItems {
            sql += " AND te.balance > 0"
        }
        sql.append(" ORDER BY \(SQL.order)")
        if let limit {
            sql.append(" LIMIT \(limit)")
        }
        return db.select(with: sql)
    }
    
    public func defaultTransferToken() -> MixinTokenItem? {
        if let id = AppGroupUserDefaults.Wallet.defaultTransferAssetId, !id.isEmpty, let token = tokenItem(assetID: id), token.decimalBalance > 0, token.isDisplayable {
            return token
        } else {
            let sql = "\(SQL.selector) WHERE \(SQL.displayable) AND te.balance > 0 ORDER BY \(SQL.order) LIMIT 1"
            return UserDatabase.current.select(with: sql)
        }
    }
    
    public func positiveBalancedTokens(assetIDs: [String]) -> [MixinTokenItem] {
        var query = GRDB.SQL(sql: "\(SQL.selector) WHERE \(SQL.displayable) AND te.balance > 0")
        if !assetIDs.isEmpty {
            query.append(literal: " AND t.asset_id IN \(assetIDs)")
        }
        query.append(sql: " ORDER BY \(SQL.order)")
        return db.select(with: query)
    }
    
    public func positiveBalancedTokens() -> [MixinTokenItem] {
        db.select(with: "\(SQL.selector) WHERE \(SQL.displayable) AND te.balance > 0 ORDER BY \(SQL.order)")
    }
    
    public func appTokens(ids: [String]) -> [AppToken] {
        var query: GRDB.SQL = """
            SELECT t.asset_id, ifnull(te.balance,'0') AS balance, t.chain_id, t.symbol, t.name, t.icon_url
            FROM tokens t
                LEFT JOIN tokens_extra te ON t.asset_id = te.asset_id
        """
        if !ids.isEmpty {
            query.append(literal: "\nWHERE t.asset_id IN \(ids)")
        }
        return db.select(with: query)
    }
    
    public func tradeOrderToken(id: String) -> TradeOrder.Token? {
        let sql = """
        SELECT t.asset_id, t.name, t.symbol, t.icon_url, 
            c.chain_id AS chain_id, c.name AS chain_name, c.symbol AS chain_symbol,
            c.icon_url AS chain_icon_url, c.threshold AS chain_threshold,
            c.withdrawal_memo_possibility AS chain_withdrawal_memo_possibility
        FROM tokens t
            LEFT JOIN chains c ON t.chain_id = c.chain_id
        WHERE t.asset_id = ?
        """
        return db.select(with: sql, arguments: [id])
    }
    
    public func tradeOrderTokens() -> [TradeOrder.Token] {
        db.select(with: """
        SELECT t.asset_id, t.name, t.symbol, t.icon_url, 
            c.chain_id AS chain_id, c.name AS chain_name, c.symbol AS chain_symbol,
            c.icon_url AS chain_icon_url, c.threshold AS chain_threshold,
            c.withdrawal_memo_possibility AS chain_withdrawal_memo_possibility
        FROM tokens t
            LEFT JOIN chains c ON t.chain_id = c.chain_id
        WHERE \(SQL.displayable)
        """)
    }
    
    public func usdBalanceSum(includesHiddenTokens: Bool) -> Decimal {
        var sql = """
        SELECT SUM(ifnull(te.balance,'0') * t.price_usd)
        FROM tokens t
            LEFT JOIN tokens_extra te ON t.asset_id = te.asset_id
        """
        sql += "\nWHERE \(SQL.displayable)"
        if !includesHiddenTokens {
            sql += " AND NOT ifnull(te.hidden,FALSE)"
        }
        return db.select(with: sql) ?? 0
    }
    
    public func walletDigest() -> WalletDigest {
        let digests: [TokenDigest] = db.select(with: """
        SELECT t.asset_id, t.symbol, t.name, t.icon_url, t.price_usd, te.balance
        FROM tokens t
            INNER JOIN tokens_extra te ON t.asset_id = te.asset_id
        WHERE \(SQL.displayable) AND ifnull(te.hidden,FALSE) IS FALSE
            AND CAST(t.price_usd * te.balance AS REAL) > 0
        ORDER BY t.price_usd * te.balance DESC
        """)
        let chainIDs = ChainDAO.shared.allChainIDs()
        return WalletDigest(
            wallet: .privacy,
            tokens: digests,
            supportedChainIDs: chainIDs,
            hasLegacyAddress: false
        )
    }
    
    public func usdPrice(assetID: String) -> Decimal? {
        db.select(
            with: "SELECT price_usd FROM tokens WHERE asset_id = ?",
            arguments: [assetID]
        )
    }
    
    public func visibleAssetBalances() -> [PrivacyAssetBalance] {
        let sql = """
        SELECT t.asset_id, ifnull(te.balance, '0') AS balance, t.price_usd, t.change_usd
        FROM tokens t
            LEFT JOIN tokens_extra te ON t.asset_id = te.asset_id
        WHERE \(SQL.displayable) AND NOT ifnull(te.hidden, FALSE)
        """
        return db.select(with: sql)
    }
    
    public func privacyAssetMetas(kernelAssetIDs: [String]) -> [PrivacyAssetMeta] {
        guard !kernelAssetIDs.isEmpty else {
            return []
        }
        let chunkSize = 500
        var results: [PrivacyAssetMeta] = []
        for start in stride(from: 0, to: kernelAssetIDs.count, by: chunkSize) {
            let chunk = Array(kernelAssetIDs[start..<min(start + chunkSize, kernelAssetIDs.count)])
            let query: GRDB.SQL = """
                SELECT t.asset_id, t.kernel_asset_id, ifnull(te.balance, '0') AS balance, t.price_usd, t.change_usd, te.hidden
                FROM tokens t
                    LEFT JOIN tokens_extra te ON t.asset_id = te.asset_id
                WHERE t.kernel_asset_id IN \(chunk) AND ifnull(t.primitive_asset_id, '') = ''
                """
            results.append(contentsOf: db.select(with: query))
        }
        return results
    }
    
    public func existingKernelAssetIDs(in kernelAssetIDs: [String], database: Database) -> Set<String> {
        guard !kernelAssetIDs.isEmpty else {
            return []
        }
        let chunkSize = 500
        var existing: Set<String> = []
        for start in stride(from: 0, to: kernelAssetIDs.count, by: chunkSize) {
            let chunk = Array(kernelAssetIDs[start..<min(start + chunkSize, kernelAssetIDs.count)])
            let query: GRDB.SQL = "SELECT kernel_asset_id FROM tokens WHERE kernel_asset_id IN \(chunk)"
            let ids: [String] = database.select(with: query)
            existing.formUnion(ids)
        }
        return existing
    }
    
    public func insertOrIgnore(
        assets: [MixinToken],
        database: Database,
        shouldCommit: () -> Bool,
    ) throws -> Bool {
        guard !assets.isEmpty else {
            return true
        }
        return try database.writeAndReturnError { db in
            guard shouldCommit() else {
                return false
            }
            try assets.insert(db, onConflict: .ignore)
            return true
        }
    }
    
    public func save(assets: [MixinToken], completion: (() -> Void)? = nil) {
        guard !assets.isEmpty else {
            return
        }
        db.save(assets) { _ in
            let center = NotificationCenter.default
            if assets.count == 1 {
                center.post(onMainThread: Self.tokensDidChangeNotification,
                            object: self,
                            userInfo: [Self.UserInfoKey.assetId: assets[0].assetID])
            } else {
                center.post(onMainThread: Self.tokensDidChangeNotification,
                            object: nil)
            }
            completion?()
        }
    }
    
    public func save(token: MixinToken) {
        db.save(token)
    }
    
    public func saveAndFetch(token: MixinToken) -> MixinTokenItem? {
        try! db.writeAndReturnError { db in
            try token.save(db)
            return try MixinTokenItem.fetchOne(db, sql: SQL.selectWithAssetID, arguments: [token.assetID])
        }
    }
    
}
