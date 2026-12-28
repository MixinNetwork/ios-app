import Foundation
import GRDB

public final class Web3TokenDAO: Web3DAO {
    
    enum SQL {
        
        static let selector = """
            SELECT t.*, 
                c.icon_url AS chain_icon_url, c.name AS chain_name, c.symbol AS chain_symbol,
                c.threshold AS chain_threshold, 
                c.withdrawal_memo_possibility AS chain_withdrawal_memo_possibility,
                ifnull(te.hidden,FALSE) AS hidden
            FROM tokens t
                LEFT JOIN chains c ON t.chain_id = c.chain_id
                LEFT JOIN tokens_extra te ON t.wallet_id = te.wallet_id AND t.asset_id = te.asset_id
        """
        
        static let order = """
            ORDER BY t.amount * t.price_usd DESC,
                cast(t.amount AS REAL) DESC,
                cast(t.price_usd AS REAL) DESC,
                t.name ASC,
                c.name ASC
        """
        
        static let tokenDigests = """
            SELECT t.asset_id, t.symbol, t.name, t.icon_url, t.price_usd, t.amount AS balance
            FROM tokens t
                LEFT JOIN tokens_extra te ON t.wallet_id = te.wallet_id AND t.asset_id = te.asset_id
            WHERE t.wallet_id = ?
                AND ifnull(te.hidden,FALSE) IS FALSE
                AND CAST(t.price_usd * t.amount AS REAL) > 0
            ORDER BY t.price_usd * t.amount DESC
        """
        
    }
    
    public static let shared = Web3TokenDAO()
    
    public static let tokensDidChangeNotification = Notification.Name("one.mixin.services.Web3TokenDAO.Change")
    public static let walletIDUserInfoKey = "w"
    
    public func assetID(assetKey: String) -> String? {
        db.select(with: "SELECT asset_id FROM tokens WHERE asset_key = ?", arguments: [assetKey])
    }
    
    public func tokens<C: Collection<String>>(assetIDs: C) -> [String: Web3Token] {
        guard !assetIDs.isEmpty else {
            return [:]
        }
        let query: GRDB.SQL = "SELECT * FROM tokens WHERE asset_id IN \(assetIDs)"
        let tokens: [Web3Token] = db.select(with: query)
        return tokens.reduce(into: [:]) { results, token in
            results[token.assetID] = token
        }
    }
    
    public func token(walletID: String, assetID: String) -> Web3TokenItem? {
        let sql = "\(SQL.selector)\nWHERE t.wallet_id = ? AND t.asset_id = ?"
        return db.select(with: sql, arguments: [walletID, assetID])
    }
    
    public func token(walletID: String, assetKey: String) -> Web3TokenItem? {
        let sql = "\(SQL.selector)\nWHERE t.wallet_id = ? AND t.asset_key = ? COLLATE NOCASE"
        return db.select(with: sql, arguments: [walletID, assetKey])
    }
    
    public func token(walletID: String, chainID: String, assetKey: String) -> Web3TokenItem? {
        let collation = chainID == ChainID.tron ? "BINARY" : "NOCASE"
        let sql = "\(SQL.selector)\nWHERE t.wallet_id = ? AND t.chain_id = ? AND t.asset_key = ? COLLATE \(collation)"
        return db.select(with: sql, arguments: [walletID, chainID, assetKey])
    }
    
    public func greatestBalanceToken(walletID: String, assetIDs: any Collection<String>) -> Web3TokenItem? {
        var query = GRDB.SQL(sql: SQL.selector)
        query.append(literal: " WHERE t.wallet_id = \(walletID) AND t.amount > 0")
        if !assetIDs.isEmpty {
            query.append(literal: " AND t.asset_id IN \(assetIDs)")
        }
        query.append(sql: " ORDER BY CAST(t.amount AS REAL) DESC LIMIT 1")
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
    
    public func tradeOrderTokens(walletID: String) -> [TradeOrder.Token] {
        let sql = """
        SELECT t.asset_id, t.name, t.symbol, t.icon_url, 
            c.chain_id AS chain_id, c.name AS chain_name, c.symbol AS chain_symbol,
            c.icon_url AS chain_icon_url, c.threshold AS chain_threshold,
            c.withdrawal_memo_possibility AS chain_withdrawal_memo_possibility
        FROM tokens t
            LEFT JOIN chains c ON t.chain_id = c.chain_id
        WHERE t.wallet_id = ?
        """
        return db.select(with: sql, arguments: [walletID])
    }
    
    public func allTokens() -> [Web3TokenItem] {
        db.select(with: "\(SQL.selector)\n\(SQL.order)")
    }
    
    public func notHiddenTokens(
        walletID: String,
        includesZeroBalanceItems: Bool,
        limit: Int?,
    ) -> [Web3TokenItem] {
        var sql = """
        \(SQL.selector)
        WHERE t.wallet_id = ? AND ifnull(te.hidden,FALSE) IS FALSE
        """
        if !includesZeroBalanceItems {
            sql += " AND t.amount > 0"
        }
        sql += "\n\(SQL.order)"
        if let limit {
            sql += "\nLIMIT \(limit)"
        }
        return db.select(with: sql, arguments: [walletID])
    }
    
    public func hiddenTokens(walletID: String) -> [Web3TokenItem] {
        let sql = """
        \(SQL.selector)
        WHERE t.wallet_id = ? AND (ifnull(te.hidden,FALSE) IS TRUE)
        \(SQL.order)
        """
        return db.select(with: sql, arguments: [walletID])
    }
    
    public func tokens(walletID: String, ids: any Collection<String>) -> [Web3Token] {
        guard !ids.isEmpty else {
            return []
        }
        let sql: GRDB.SQL = "SELECT * FROM tokens WHERE wallet_id = \(walletID) AND asset_id IN \(ids)"
        return db.select(with: sql)
    }
    
    public func tokenItems(ids: any Collection<String>) -> [Web3TokenItem] {
        guard !ids.isEmpty else {
            return []
        }
        var query = GRDB.SQL(sql: SQL.selector)
        query.append(literal: "\nWHERE t.asset_id IN \(ids)")
        return db.select(with: query)
    }
    
    public func tokenItems(walletID: String, ids: any Collection<String>) -> [Web3TokenItem] {
        guard !ids.isEmpty else {
            return []
        }
        var query = GRDB.SQL(sql: SQL.selector)
        query.append(literal: "\nWHERE t.wallet_id = \(walletID) AND t.asset_id IN \(ids)")
        return db.select(with: query)
    }
    
    public func inexistAssetIDs(walletID: String, in assetIDs: any Collection<String>) -> [String] {
        guard !assetIDs.isEmpty else {
            return []
        }
        let values = assetIDs.map({ "('\($0)')" }).joined(separator: ",")
        return db.select(
            with: """
            WITH q(id) AS (VALUES \(values))
            SELECT q.id
            FROM q
                LEFT JOIN tokens t ON q.id = t.asset_id
                    AND t.wallet_id = ?
            WHERE t.asset_id IS NULL
            """,
            arguments: [walletID]
        )
    }
    
    public func search(
        walletID: String,
        keyword: String,
        includesZeroBalanceItems: Bool,
        limit: Int?
    ) -> [Web3TokenItem] {
        var sql = """
        \(SQL.selector)
        WHERE t.wallet_id = :id
            AND (t.level >= 10 OR hidden IS FALSE)
            AND (
                t.name LIKE :keyword
                OR t.symbol LIKE :keyword
                OR (t.chain_id = :tronChainID AND t.asset_key = :exactKeyword COLLATE BINARY)
            )
        """
        if !includesZeroBalanceItems {
            sql += "\nAND t.amount > 0"
        }
        if let limit = limit {
            sql += " LIMIT \(limit)"
        }
        return db.select(
            with: sql,
            arguments: [
                "id": walletID,
                "keyword": "%\(keyword)%",
                "tronChainID": ChainID.tron,
                "exactKeyword": keyword,
            ]
        )
    }
    
    // Key is asset id, value is symbol
    public func tokenSymbols(ids: any Collection<String>) -> [String: String] {
        db.select(
            keyColumn: Web3Token.column(of: .assetID),
            valueColumn: Web3Token.column(of: .symbol),
            from: Web3Token.self,
            where: ids.contains(Web3Token.column(of: .assetID))
        )
    }
    
    public func amount(walletID: String, assetID: String) -> String? {
        db.select(
            with: "SELECT amount FROM tokens WHERE wallet_id = ? AND asset_id = ?",
            arguments: [walletID, assetID]
        )
    }
    
    public func level(walletID: String, assetID: String) -> Int? {
        db.select(
            with: "SELECT level FROM tokens WHERE wallet_id = ? AND asset_id = ?",
            arguments: [walletID, assetID]
        )
    }
    
    public func notHiddenUSDBalanceSum(walletID: String) -> Decimal {
        let sql = """
        SELECT SUM(t.amount * t.price_usd)
        FROM tokens t
            LEFT JOIN tokens_extra te ON t.wallet_id = te.wallet_id AND t.asset_id = te.asset_id
        WHERE t.wallet_id = ? AND NOT ifnull(te.hidden,FALSE)        
        """
        return db.select(with: sql, arguments: [walletID]) ?? 0
    }
    
    public func save(tokens: [Web3Token], zeroOutOthers: Bool) {
        guard let walletID = tokens.first?.walletID else {
            return
        }
        let outputBasedAssetIDs: Set<String> = [AssetID.btc, AssetID.pearl]
        db.write { db in
            let walletCategory: Web3Wallet.Category? = try {
                let value = try String.fetchOne(
                    db,
                    sql: "SELECT category FROM wallets WHERE wallet_id = ?",
                    arguments: [walletID]
                )
                return if let value {
                    Web3Wallet.Category(rawValue: value)
                } else {
                    nil
                }
            }()
            for token in tokens {
                try token.save(db)
                switch walletCategory {
                case .classic, .importedMnemonic, .importedPrivateKey:
                    if outputBasedAssetIDs.contains(token.assetID) {
                        let address = try Web3AddressDAO.shared.destination(
                            walletID: token.walletID,
                            chainID: token.chainID,
                            db: db
                        )
                        if let address {
                            try updateAmountByOutputs(
                                walletID: token.walletID,
                                address: address,
                                assetID: token.assetID,
                                db: db,
                                postTokenChangeNofication: false,
                            )
                        }
                    }
                case .watchAddress, .none:
                    // Use `token.amount` instead of calculating outputs for watch wallets
                    break
                }
                if token.level < Web3Reputation.Level.unknown.rawValue {
                    let extra = Web3TokenExtra(
                        walletID: token.walletID,
                        assetID: token.assetID,
                        isHidden: true
                    )
                    try extra.insert(db, onConflict: .ignore)
                }
            }
            if zeroOutOthers {
                let notUpdatedAssetIDs = try String
                    .fetchSet(
                        db,
                        sql: "SELECT asset_id FROM tokens WHERE wallet_id = ?",
                        arguments: [walletID]
                    )
                    .subtracting(tokens.map(\.assetID))
                if !notUpdatedAssetIDs.isEmpty {
                    try db.execute(literal: """
                    UPDATE tokens
                    SET amount = '0'
                    WHERE wallet_id = \(walletID)
                        AND asset_id IN \(notUpdatedAssetIDs)
                    """)
                }
            }
            db.afterNextTransaction { _ in
                NotificationCenter.default.post(
                    onMainThread: Self.tokensDidChangeNotification,
                    object: self,
                    userInfo: [Self.walletIDUserInfoKey: walletID]
                )
            }
        }
    }
    
    public func updateAmountByOutputs(
        walletID: String,
        address: String,
        assetID: String,
        db: GRDB.Database,
        postTokenChangeNofication: Bool,
    ) throws {
        let balance = try Web3OutputDAO.shared.availableBalance(
            address: address,
            assetID: assetID,
            db: db
        )
        try db.execute(
            sql: "UPDATE tokens SET amount = ? WHERE wallet_id = ? AND asset_id = ?",
            arguments: [balance, walletID, assetID]
        )
        if postTokenChangeNofication {
            db.afterNextTransaction { _ in
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: Self.tokensDidChangeNotification,
                        object: self,
                        userInfo: [Self.walletIDUserInfoKey: walletID]
                    )
                }
            }
        }
    }
    
}
