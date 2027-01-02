import Foundation
import GRDB
import MixinClient

extension Web3Store {
    
    struct Tokens: Sendable {
        
        let database: ManagedDatabaseExecutor
        
        static func updateAmountByOutputs(
            walletID: String,
            address: String,
            assetID: String,
            in db: GRDB.Database,
            postTokenChangeNotification: Bool,
        ) throws {
            let balance = try Web3Store.Outputs.availableBalance(
                address: address,
                assetID: assetID,
                in: db,
            )
            try db.execute(
                sql: "UPDATE tokens SET amount = ? WHERE wallet_id = ? AND asset_id = ?",
                arguments: [balance, walletID, assetID],
            )
            if postTokenChangeNotification {
                db.afterNextTransaction { _ in
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(
                            name: Web3TokenDAO.tokensDidChangeNotification,
                            object: nil,
                            userInfo: [Web3TokenDAO.walletIDUserInfoKey: walletID],
                        )
                    }
                }
            }
        }
        
        func assetID(assetKey: String) async throws -> String? {
            try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT asset_id FROM tokens WHERE asset_key = ?",
                    arguments: [assetKey],
                )
            }
        }
        
        func tokens(assetIDs: [String]) async throws -> [String: Web3Token] {
            guard !assetIDs.isEmpty else {
                return [:]
            }
            return try await database.read { db in
                let query: GRDB.SQL = "SELECT * FROM tokens WHERE asset_id IN \(assetIDs)"
                let (sql, arguments) = try query.build(db)
                let tokens = try Web3Token.fetchAll(db, sql: sql, arguments: arguments)
                return tokens.reduce(into: [:]) { results, token in
                    results[token.assetID] = token
                }
            }
        }
        
        func token(
            walletID: String,
            assetID: String,
        ) async throws -> Web3TokenItem? {
            let sql = "\(Web3TokenDAO.SQL.selector)\nWHERE t.wallet_id = ? AND t.asset_id = ?"
            return try await database.read { db in
                try Web3TokenItem.fetchOne(
                    db,
                    sql: sql,
                    arguments: [walletID, assetID],
                )
            }
        }
        
        func token(
            walletID: String,
            assetKey: String,
        ) async throws -> Web3TokenItem? {
            let sql = "\(Web3TokenDAO.SQL.selector)\nWHERE t.wallet_id = ? AND t.asset_key = ? COLLATE NOCASE"
            return try await database.read { db in
                try Web3TokenItem.fetchOne(
                    db,
                    sql: sql,
                    arguments: [walletID, assetKey],
                )
            }
        }
        
        func greatestBalanceToken(
            walletID: String,
            assetIDs: [String],
        ) async throws -> Web3TokenItem? {
            try await database.read { db in
                var query = GRDB.SQL(sql: Web3TokenDAO.SQL.selector)
                query.append(literal: " WHERE t.wallet_id = \(walletID) AND t.amount > 0")
                if !assetIDs.isEmpty {
                    query.append(literal: " AND t.asset_id IN \(assetIDs)")
                }
                query.append(sql: " ORDER BY CAST(t.amount AS REAL) DESC LIMIT 1")
                let (sql, arguments) = try query.build(db)
                return try Web3TokenItem.fetchOne(db, sql: sql, arguments: arguments)
            }
        }
        
        func tradeOrderToken(id: String) async throws -> TradeOrder.Token? {
            let sql = """
            SELECT t.asset_id, t.name, t.symbol, t.icon_url,
                c.chain_id AS chain_id, c.name AS chain_name, c.symbol AS chain_symbol,
                c.icon_url AS chain_icon_url, c.threshold AS chain_threshold,
                c.withdrawal_memo_possibility AS chain_withdrawal_memo_possibility
            FROM tokens t
                LEFT JOIN chains c ON t.chain_id = c.chain_id
            WHERE t.asset_id = ?
            """
            return try await database.read { db in
                try TradeOrder.Token.fetchOne(db, sql: sql, arguments: [id])
            }
        }
        
        func tradeOrderTokens(walletID: String) async throws -> [TradeOrder.Token] {
            let sql = """
            SELECT t.asset_id, t.name, t.symbol, t.icon_url,
                c.chain_id AS chain_id, c.name AS chain_name, c.symbol AS chain_symbol,
                c.icon_url AS chain_icon_url, c.threshold AS chain_threshold,
                c.withdrawal_memo_possibility AS chain_withdrawal_memo_possibility
            FROM tokens t
                LEFT JOIN chains c ON t.chain_id = c.chain_id
            WHERE t.wallet_id = ?
            """
            return try await database.read { db in
                try TradeOrder.Token.fetchAll(db, sql: sql, arguments: [walletID])
            }
        }
        
        func allTokens() async throws -> [Web3TokenItem] {
            let sql = "\(Web3TokenDAO.SQL.selector)\n\(Web3TokenDAO.SQL.order)"
            return try await database.read { db in
                try Web3TokenItem.fetchAll(db, sql: sql)
            }
        }
        
        func notHiddenTokens(
            walletID: String,
            includesZeroBalanceItems: Bool,
            limit: Int?,
        ) async throws -> [Web3TokenItem] {
            var sql = """
            \(Web3TokenDAO.SQL.selector)
            WHERE t.wallet_id = ? AND ifnull(te.hidden,FALSE) IS FALSE
            """
            if !includesZeroBalanceItems {
                sql += " AND t.amount > 0"
            }
            sql += "\n\(Web3TokenDAO.SQL.order)"
            if let limit {
                sql += "\nLIMIT \(limit)"
            }
            let querySQL = sql
            return try await database.read { db in
                try Web3TokenItem.fetchAll(db, sql: querySQL, arguments: [walletID])
            }
        }
        
        func hiddenTokens(walletID: String) async throws -> [Web3TokenItem] {
            let sql = """
            \(Web3TokenDAO.SQL.selector)
            WHERE t.wallet_id = ? AND (ifnull(te.hidden,FALSE) IS TRUE)
            \(Web3TokenDAO.SQL.order)
            """
            return try await database.read { db in
                try Web3TokenItem.fetchAll(db, sql: sql, arguments: [walletID])
            }
        }
        
        func tokens(
            walletID: String,
            ids: [String],
        ) async throws -> [Web3Token] {
            guard !ids.isEmpty else {
                return []
            }
            return try await database.read { db in
                let query: GRDB.SQL = "SELECT * FROM tokens WHERE wallet_id = \(walletID) AND asset_id IN \(ids)"
                let (sql, arguments) = try query.build(db)
                return try Web3Token.fetchAll(db, sql: sql, arguments: arguments)
            }
        }
        
        func tokenItems(ids: [String]) async throws -> [Web3TokenItem] {
            guard !ids.isEmpty else {
                return []
            }
            return try await database.read { db in
                var query = GRDB.SQL(sql: Web3TokenDAO.SQL.selector)
                query.append(literal: "\nWHERE t.asset_id IN \(ids)")
                let (sql, arguments) = try query.build(db)
                return try Web3TokenItem.fetchAll(db, sql: sql, arguments: arguments)
            }
        }
        
        func tokenItems(
            walletID: String,
            ids: [String],
        ) async throws -> [Web3TokenItem] {
            guard !ids.isEmpty else {
                return []
            }
            return try await database.read { db in
                var query = GRDB.SQL(sql: Web3TokenDAO.SQL.selector)
                query.append(literal: "\nWHERE t.wallet_id = \(walletID) AND t.asset_id IN \(ids)")
                let (sql, arguments) = try query.build(db)
                return try Web3TokenItem.fetchAll(db, sql: sql, arguments: arguments)
            }
        }
        
        func inexistAssetIDs(
            walletID: String,
            in assetIDs: [String],
        ) async throws -> [String] {
            guard !assetIDs.isEmpty else {
                return []
            }
            let placeholders = Array(repeating: "(?)", count: assetIDs.count).joined(separator: ",")
            let sql = """
            WITH q(id) AS (VALUES \(placeholders))
            SELECT q.id
            FROM q
                LEFT JOIN tokens t ON q.id = t.asset_id
                    AND t.wallet_id = ?
            WHERE t.asset_id IS NULL
            """
            let statementArguments = StatementArguments(assetIDs + [walletID])
            return try await database.read { db in
                try String.fetchAll(db, sql: sql, arguments: statementArguments)
            }
        }
        
        func search(
            walletID: String,
            keyword: String,
            includesZeroBalanceItems: Bool,
            limit: Int?,
        ) async throws -> [Web3TokenItem] {
            var sql = """
            \(Web3TokenDAO.SQL.selector)
            WHERE t.wallet_id = :id
                AND (t.level >= 10 OR hidden IS FALSE)
                AND (t.name LIKE :keyword OR t.symbol LIKE :keyword)
            """
            if !includesZeroBalanceItems {
                sql += "\nAND t.amount > 0"
            }
            if let limit {
                sql += " LIMIT \(limit)"
            }
            let querySQL = sql
            return try await database.read { db in
                try Web3TokenItem.fetchAll(
                    db,
                    sql: querySQL,
                    arguments: [
                        "id": walletID,
                        "keyword": "%\(keyword)%",
                    ],
                )
            }
        }
        
        // Key is asset id, value is symbol
        func tokenSymbols(ids: [String]) async throws -> [String: String] {
            guard !ids.isEmpty else {
                return [:]
            }
            return try await database.read { db in
                let query: GRDB.SQL = "SELECT asset_id, symbol FROM tokens WHERE asset_id IN \(ids)"
                let (sql, arguments) = try query.build(db)
                var symbols: [String: String] = [:]
                let rows = try Row.fetchCursor(db, sql: sql, arguments: arguments)
                while let row = try rows.next() {
                    guard let assetID: String = row["asset_id"],
                          let symbol: String = row["symbol"]
                    else {
                        continue
                    }
                    symbols[assetID] = symbol
                }
                return symbols
            }
        }
        
        func amount(
            walletID: String,
            assetID: String,
        ) async throws -> String? {
            try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT amount FROM tokens WHERE wallet_id = ? AND asset_id = ?",
                    arguments: [walletID, assetID],
                )
            }
        }
        
        func level(
            walletID: String,
            assetID: String,
        ) async throws -> Int? {
            try await database.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT level FROM tokens WHERE wallet_id = ? AND asset_id = ?",
                    arguments: [walletID, assetID],
                )
            }
        }
        
        func notHiddenUSDBalanceSum(walletID: String) async throws -> Decimal {
            let sql = """
            SELECT SUM(t.amount * t.price_usd)
            FROM tokens t
                LEFT JOIN tokens_extra te ON t.wallet_id = te.wallet_id AND t.asset_id = te.asset_id
            WHERE t.wallet_id = ? AND NOT ifnull(te.hidden,FALSE)
            """
            return try await database.read { db in
                try Decimal.fetchOne(db, sql: sql, arguments: [walletID]) ?? 0
            }
        }
        
        func save(
            tokens: [Web3Token],
            zeroOutOthers: Bool,
        ) async throws {
            guard let walletID = tokens.first?.walletID else {
                return
            }
            let outputBasedAssetIDs: Set<String> = [AssetID.btc, AssetID.pearl]
            try await database.write { db in
                let categoryRawValue = try String.fetchOne(
                    db,
                    sql: "SELECT category FROM wallets WHERE wallet_id = ?",
                    arguments: [walletID],
                )
                let walletCategory = categoryRawValue.flatMap(Web3Wallet.Category.init(rawValue:))
                for token in tokens {
                    try token.save(db)
                    switch walletCategory {
                    case .classic, .importedMnemonic, .importedPrivateKey:
                        if outputBasedAssetIDs.contains(token.assetID) {
                            let address = try Web3Store.Addresses.destination(
                                walletID: token.walletID,
                                chainID: token.chainID,
                                in: db,
                            )
                            if let address {
                                try Self.updateAmountByOutputs(
                                    walletID: token.walletID,
                                    address: address,
                                    assetID: token.assetID,
                                    in: db,
                                    postTokenChangeNotification: false,
                                )
                            }
                        }
                    case .watchAddress, .none:
                        break
                    }
                    if token.level < Web3Reputation.Level.unknown.rawValue {
                        let extra = Web3TokenExtra(
                            walletID: token.walletID,
                            assetID: token.assetID,
                            isHidden: true,
                        )
                        try extra.insert(db, onConflict: .ignore)
                    }
                }
                if zeroOutOthers {
                    let notUpdatedAssetIDs = try String
                        .fetchSet(
                            db,
                            sql: "SELECT asset_id FROM tokens WHERE wallet_id = ?",
                            arguments: [walletID],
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
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Web3TokenDAO.tokensDidChangeNotification,
                    object: self,
                    userInfo: [Web3TokenDAO.walletIDUserInfoKey: walletID],
                )
            }
        }
        
        func isHidden(
            walletID: String,
            assetID: String,
        ) async throws -> Bool {
            try await database.read { db in
                try Bool.fetchOne(
                    db,
                    sql: "SELECT hidden FROM tokens_extra WHERE wallet_id = ? AND asset_id = ?",
                    arguments: [walletID, assetID],
                ) ?? false
            }
        }
        
        func hide(
            walletID: String,
            assetID: String,
        ) async throws {
            let extra = Web3TokenExtra(walletID: walletID, assetID: assetID, isHidden: true)
            try await database.write { db in
                try extra.save(db)
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Web3TokenExtraDAO.tokenVisibilityDidChangeNotification,
                    object: self,
                )
            }
        }
        
        func unhide(
            walletID: String,
            assetID: String,
        ) async throws {
            let sql = """
            INSERT INTO tokens_extra(
                wallet_id, asset_id, hidden
            ) VALUES (
                :wallet_id, :asset_id, :hidden
            )
            ON CONFLICT(wallet_id, asset_id) DO UPDATE SET hidden = :hidden
            """
            try await database.write { db in
                try db.execute(
                    sql: sql,
                    arguments: [
                        "wallet_id": walletID,
                        "asset_id": assetID,
                        "hidden": false,
                    ],
                )
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Web3TokenExtraDAO.tokenVisibilityDidChangeNotification,
                    object: self,
                )
            }
        }
        
    }
    
}
