import Foundation
import GRDB
import MixinClient
import MixinReporting

extension Web3Store {
    
    struct Transactions: Sendable {
        
        let database: ManagedDatabaseExecutor
        
        static func setTransactionStatusNotFound(
            hash: String,
            chainID: String,
            address: String,
            in db: GRDB.Database,
        ) throws {
            try db.execute(
                sql: """
                UPDATE transactions
                SET status = ?
                WHERE transaction_hash = ?
                    AND chain_id = ?
                    AND address = ?
                    AND status = ?
                """,
                arguments: [
                    Web3RawTransaction.State.notFound.rawValue,
                    hash,
                    chainID,
                    address,
                    Web3RawTransaction.State.pending.rawValue,
                ],
            )
            let transaction = try Web3Transaction.fetchOne(
                db,
                sql: """
                SELECT *
                FROM transactions
                WHERE transaction_hash = ?
                    AND chain_id = ?
                    AND address = ?
                """,
                arguments: [hash, chainID, address],
            )
            if let transaction {
                db.afterNextTransaction { _ in
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(
                            name: Web3TransactionDAO.transactionDidUpdateNotification,
                            object: nil,
                            userInfo: [Web3TransactionDAO.UserInfoKey.transactions: [transaction]],
                        )
                    }
                }
            }
        }
        
        func transaction(
            hash: String,
            chainID: String,
            address: String,
        ) async throws -> Web3Transaction? {
            try await database.read { db in
                try Web3Transaction.fetchOne(
                    db,
                    sql: "SELECT * FROM transactions WHERE transaction_hash = ? AND chain_id = ? AND address = ?",
                    arguments: [hash, chainID, address],
                )
            }
        }
        
        func transactions(
            walletID: String,
            assetID: String,
            limit: Int,
        ) async throws -> [Web3Transaction] {
            let sql = """
            SELECT txn.*
            FROM transactions txn
                LEFT JOIN tokens t ON t.asset_id = :asset_id AND t.wallet_id = :wallet_id
            WHERE txn.address IN (SELECT DISTINCT destination FROM addresses WHERE wallet_id = :wallet_id)
                AND (txn.send_asset_id = :asset_id OR txn.receive_asset_id = :asset_id)
                AND (t.level < :unknown_level OR txn.level >= :unknown_level)
            ORDER BY txn.transaction_at DESC
            LIMIT :limit
            """
            return try await database.read { db in
                try Web3Transaction.fetchAll(
                    db,
                    sql: sql,
                    arguments: [
                        "wallet_id": walletID,
                        "asset_id": assetID,
                        "unknown_level": Web3Reputation.Level.unknown.rawValue,
                        "limit": limit,
                    ],
                )
            }
        }
        
        func pendingTransactions(walletID: String) async throws -> [Web3Transaction] {
            let sql = """
            SELECT * FROM transactions txn
            WHERE txn.status = ?
                AND txn.address IN (SELECT DISTINCT destination FROM addresses WHERE wallet_id = ?)
            ORDER BY txn.transaction_at DESC
            """
            return try await database.read { db in
                try Web3Transaction.fetchAll(
                    db,
                    sql: sql,
                    arguments: [Web3RawTransaction.State.pending.rawValue, walletID],
                )
            }
        }
        
        func transactions(
            walletID: String,
            offset: Web3TransactionDAO.Offset?,
            filter: Web3Transaction.Filter,
            order: Web3Transaction.Order,
            limit: Int,
        ) async throws -> [Web3Transaction] {
            let filterType = filter.type
            let assetIDs = filter.tokens.map(\.assetID)
            let filterVerifiedOnly = filter.reputationOptions.isEmpty
            let hasAddressFilter = !filter.addresses.isEmpty
            let addresses = filter.addresses.compactMap { address -> (chainID: String, destination: String)? in
                // The address book is shared with privacy wallets, so tagged addresses can still reach here.
                // Web3 transactions have no memo/tag, so exclude tagged entries rather than matching by destination alone.
                guard address.tag.isEmpty else {
                    return nil
                }
                return (chainID: address.chainId, destination: address.destination)
            }
            if hasAddressFilter && addresses.isEmpty {
                return []
            }
            let startDate = filter.startDate.map { $0.rfc3339String() }
            let endDate = filter.endDate.map { $0.rfc3339String() }
            let offsetAt: (transactionAt: String, isAfter: Bool, includesOffset: Bool)? = switch offset {
            case .none:
                nil
            case let .before(transaction, includesOffset):
                (transaction.transactionAt, false, includesOffset)
            case let .after(transaction, includesOffset):
                (transaction.transactionAt, true, includesOffset)
            }
            let isNewest: Bool = switch order {
            case .newest:
                true
            case .oldest:
                false
            }
            
            return try await database.read { db in
                var query = GRDB.SQL(sql: "SELECT * from transactions txn\n")
                var conditions: [GRDB.SQL] = [
                    "txn.address IN (SELECT DISTINCT destination FROM addresses WHERE wallet_id = \(walletID))",
                ]
                switch filterType {
                case .none:
                    break
                case .receive:
                    conditions.append("txn.transaction_type = 'transfer_in'")
                case .send:
                    conditions.append("txn.transaction_type = 'transfer_out'")
                case .swap:
                    conditions.append("txn.transaction_type = 'swap'")
                case .approval:
                    conditions.append("txn.transaction_type = 'approval'")
                case .pending:
                    conditions.append("txn.status = 'pending'")
                }
                if !assetIDs.isEmpty {
                    let assetConditions: [GRDB.SQL] = [
                        "txn.send_asset_id IN \(assetIDs)",
                        "txn.receive_asset_id IN \(assetIDs)",
                    ]
                    conditions.append("\(assetConditions.joined(operator: .or))")
                }
                if filterVerifiedOnly {
                    conditions.append("txn.level >= 10")
                }
                var recipientConditions: [GRDB.SQL] = []
                for address in addresses {
                    let keyword = "%\"\(address.destination.sqlEscaped)\"%"
                    recipientConditions.append(
                        "txn.chain_id = \(address.chainID) AND txn.transaction_type = 'transfer_in' AND txn.senders LIKE \(keyword) ESCAPE '/'",
                    )
                    recipientConditions.append(
                        "txn.chain_id = \(address.chainID) AND txn.transaction_type = 'transfer_out' AND txn.receivers LIKE \(keyword) ESCAPE '/'",
                    )
                }
                if !recipientConditions.isEmpty {
                    conditions.append("\(recipientConditions.joined(operator: .or))")
                }
                if let startDate {
                    conditions.append("txn.transaction_at >= \(startDate)")
                }
                if let endDate {
                    conditions.append("txn.transaction_at <= \(endDate)")
                }
                if let offsetAt {
                    let useGreaterThan = (isNewest && !offsetAt.isAfter) || (!isNewest && offsetAt.isAfter)
                    if useGreaterThan {
                        if offsetAt.includesOffset {
                            conditions.append("txn.transaction_at >= \(offsetAt.transactionAt)")
                        } else {
                            conditions.append("txn.transaction_at > \(offsetAt.transactionAt)")
                        }
                    } else {
                        if offsetAt.includesOffset {
                            conditions.append("txn.transaction_at <= \(offsetAt.transactionAt)")
                        } else {
                            conditions.append("txn.transaction_at < \(offsetAt.transactionAt)")
                        }
                    }
                }
                query.append(literal: "WHERE \(conditions.joined(operator: .and))\n")
                
                let reverseResults: Bool
                if isNewest {
                    if let offsetAt, !offsetAt.isAfter {
                        query.append(sql: "ORDER BY txn.transaction_at ASC")
                        reverseResults = true
                    } else {
                        query.append(sql: "ORDER BY txn.transaction_at DESC")
                        reverseResults = false
                    }
                } else {
                    if let offsetAt, !offsetAt.isAfter {
                        query.append(sql: "ORDER BY txn.transaction_at DESC")
                        reverseResults = true
                    } else {
                        query.append(sql: "ORDER BY txn.transaction_at ASC")
                        reverseResults = false
                    }
                }
                query.append(literal: "\nLIMIT \(limit)")
                
                let (sql, arguments) = try query.build(db)
                let results = try Web3Transaction.fetchAll(db, sql: sql, arguments: arguments)
                return reverseResults ? results.reversed() : results
            }
        }
        
        func save(
            transactions: [Web3Transaction],
            alongsideTransaction change: (@Sendable (GRDB.Database) throws -> Void)?,
        ) async throws {
            guard !transactions.isEmpty else {
                return
            }
            try await database.write { db in
                for transaction in transactions {
                    try transaction.save(db)
                }
                try change?(db)
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Web3TransactionDAO.transactionDidUpdateNotification,
                    object: self,
                    userInfo: [Web3TransactionDAO.UserInfoKey.transactions: transactions],
                )
            }
        }
        
        /// Persists a newly broadcast pending transaction. Never throws: if an in-flight write
        /// is interrupted by background suspension, waits for the database to reopen and retries once.
        func savePending(
            _ transaction: Web3Transaction,
            alongsideTransaction change: @escaping @Sendable (GRDB.Database) throws -> Void,
        ) async {
            for attempt in 0..<2 {
                do {
                    try await save(transactions: [transaction], alongsideTransaction: change)
                    return
                } catch {
                    if attempt == 0,
                       !Task.isCancelled,
                       !(error is CancellationError),
                       MixinClientError.isLifecycleInterruption(error)
                    {
                        continue
                    }
                    if !MixinClientError.isLifecycleInterruption(error) {
                        ErrorReporting.report(error: error)
                    }
                    return
                }
            }
        }
        
        func setPendingTransactionStatus(
            hash: String,
            chainID: String,
            address: String,
            state: String,
        ) async throws {
            let transaction = try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE transactions
                    SET status = ?
                    WHERE transaction_hash = ?
                        AND chain_id = ?
                        AND address = ?
                        AND status = ?
                    """,
                    arguments: [
                        state,
                        hash,
                        chainID,
                        address,
                        Web3RawTransaction.State.pending.rawValue,
                    ],
                )
                return try Web3Transaction.fetchOne(
                    db,
                    sql: """
                    SELECT *
                    FROM transactions
                    WHERE transaction_hash = ?
                        AND chain_id = ?
                        AND address = ?
                    """,
                    arguments: [hash, chainID, address],
                )
            }
            if let transaction {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: Web3TransactionDAO.transactionDidUpdateNotification,
                        object: self,
                        userInfo: [Web3TransactionDAO.UserInfoKey.transactions: [transaction]],
                    )
                }
            }
        }
        
        func updateGaslessSponsorTransaction(
            sponsorTxID: String,
            chainID: String,
            address: String,
            broadcastTxHash: String,
            alongsideTransaction change: (@Sendable (GRDB.Database) throws -> Void)?,
        ) async throws {
            let transaction = try await database.write { db in
                let transactionExists = try Int.fetchOne(
                    db,
                    sql: """
                    SELECT 1
                    FROM transactions
                    WHERE transaction_hash = :hash
                        AND chain_id = :chain_id
                        AND address = :address
                    """,
                    arguments: [
                        "hash": broadcastTxHash,
                        "chain_id": chainID,
                        "address": address,
                    ],
                ) == 1
                if transactionExists {
                    try db.execute(
                        sql: """
                        DELETE FROM transactions
                        WHERE transaction_hash = :hash
                            AND chain_id = :chain_id
                            AND address = :address
                        """,
                        arguments: [
                            "hash": sponsorTxID,
                            "chain_id": chainID,
                            "address": address,
                        ],
                    )
                } else {
                    try db.execute(
                        sql: """
                        UPDATE transactions
                        SET transaction_hash = :broadcast_tx_hash
                        WHERE transaction_hash = :sponsor_tx_id
                            AND chain_id = :chain_id
                            AND address = :address
                        """,
                        arguments: [
                            "broadcast_tx_hash": broadcastTxHash,
                            "sponsor_tx_id": sponsorTxID,
                            "chain_id": chainID,
                            "address": address,
                        ],
                    )
                }
                let transaction = try Web3Transaction.fetchOne(
                    db,
                    sql: """
                    SELECT *
                    FROM transactions
                    WHERE transaction_hash = ?
                        AND chain_id = ?
                        AND address = ?
                    """,
                    arguments: [broadcastTxHash, chainID, address],
                )
                try change?(db)
                return transaction
            }
            DispatchQueue.main.async {
                var userInfo: [String: Any] = [
                    Web3TransactionDAO.UserInfoKey.sponsorTxID: sponsorTxID,
                ]
                if let transaction {
                    userInfo[Web3TransactionDAO.UserInfoKey.transactions] = [transaction]
                }
                NotificationCenter.default.post(
                    name: Web3TransactionDAO.transactionDidUpdateNotification,
                    object: self,
                    userInfo: userInfo,
                )
            }
        }
        
        func deleteAll() async throws {
            try await database.write { db in
                try db.execute(sql: "DELETE FROM transactions")
            }
        }
        
    }
    
    struct RawTransactions: Sendable {
        
        let database: ManagedDatabaseExecutor
        
        static func updateGaslessSponsorTransaction(
            sponsorTxID: String,
            broadcastTxHash: String,
            in db: GRDB.Database,
        ) throws {
            try db.execute(
                sql: """
                UPDATE raw_transactions
                SET hash = :new_hash, raw = :new_raw
                WHERE hash = :hash
                """,
                arguments: [
                    "new_hash": broadcastTxHash,
                    "new_raw": Web3RawTransaction.gaslessBroadcastRaw(
                        broadcastTxHash: broadcastTxHash,
                    ),
                    "hash": sponsorTxID,
                ],
            )
        }
        
        func pendingRawTransaction(hash: String) async throws -> Web3RawTransaction? {
            try await database.read { db in
                try Web3RawTransaction.fetchOne(
                    db,
                    sql: "SELECT * FROM raw_transactions WHERE state = 'pending' AND hash = ?",
                    arguments: [hash],
                )
            }
        }
        
        func pendingRawTransactions(walletID: String) async throws -> [Web3RawTransaction] {
            let sql = """
            SELECT *
            FROM raw_transactions
            WHERE state = 'pending'
                AND account IN (SELECT DISTINCT destination FROM addresses WHERE wallet_id = ?)
            """
            return try await database.read { db in
                try Web3RawTransaction.fetchAll(db, sql: sql, arguments: [walletID])
            }
        }
        
        func maxEVMNativeNonce(
            walletID: String,
            chainID: String,
        ) async throws -> String? {
            let sql = """
            SELECT nonce
            FROM raw_transactions
            WHERE chain_id = ?
                AND state = 'pending'
                AND account IN (SELECT DISTINCT destination FROM addresses WHERE wallet_id = ?)
                AND raw NOT LIKE ?
            ORDER BY CAST(nonce AS INTEGER) DESC
            LIMIT 1
            """
            return try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: sql,
                    arguments: [
                        chainID,
                        walletID,
                        Web3RawTransaction.gaslessHashPrefix + "%",
                    ],
                )
            }
        }
        
        func rawTransactionExists(hash: String) async throws -> Bool {
            try await database.read { db in
                let value = try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM raw_transactions WHERE hash = ? LIMIT 1",
                    arguments: [hash],
                )
                return value == 1
            }
        }
        
        func pendingRawTransactionsCount(hashIn hashes: [String]) async throws -> Int {
            guard !hashes.isEmpty else {
                return 0
            }
            return try await database.read { db in
                let query: GRDB.SQL = "SELECT COUNT(1) FROM raw_transactions WHERE state = 'pending' AND hash IN \(hashes)"
                let (sql, arguments) = try query.build(db)
                return try Int.fetchOne(db, sql: sql, arguments: arguments) ?? 0
            }
        }
        
        func deleteRawTransaction(
            hash: String,
            alongsideTransaction change: @Sendable (GRDB.Database) throws -> Void,
        ) async throws {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM raw_transactions WHERE hash = ?",
                    arguments: [hash],
                )
                try change(db)
            }
        }
        
    }
    
    struct Orders: Sendable {
        
        static let didSaveNotification = Notification.Name("one.mixin.service.Web3OrderDAO.Save")
        static let ordersUserInfoKey = "o"
        
        let database: ManagedDatabaseExecutor
        
        func order(id: String) async throws -> TradeOrder? {
            try await database.read { db in
                try TradeOrder.fetchOne(
                    db,
                    sql: "SELECT * FROM orders WHERE order_id = ?",
                    arguments: [id],
                )
            }
        }
        
        func orders(ids: [String]) async throws -> [TradeOrder] {
            guard !ids.isEmpty else {
                return []
            }
            return try await database.read { db in
                let query: GRDB.SQL = "SELECT * FROM orders WHERE order_id IN \(ids)"
                let (sql, arguments) = try query.build(db)
                return try TradeOrder.fetchAll(db, sql: sql, arguments: arguments)
            }
        }
        
        func assetIDs(walletIDs: [String]) async throws -> [String] {
            guard !walletIDs.isEmpty else {
                return []
            }
            return try await database.read { db in
                let query: GRDB.SQL = """
                SELECT asset_id
                FROM (
                    SELECT asset_id, MAX(created_at) AS created_at
                    FROM (
                        SELECT pay_asset_id AS asset_id, created_at FROM orders WHERE wallet_id IN \(walletIDs)
                        UNION ALL
                        SELECT receive_asset_id AS asset_id, created_at FROM orders WHERE wallet_id IN \(walletIDs)
                    )
                    GROUP BY asset_id
                )
                ORDER BY created_at DESC
                """
                let (sql, arguments) = try query.build(db)
                return try String.fetchAll(db, sql: sql, arguments: arguments)
            }
        }
        
        func openOrders(
            walletID: String,
            type: TradeOrder.OrderType,
        ) async throws -> [TradeOrder] {
            let sql = """
            SELECT *
            FROM orders
            WHERE wallet_id = ?
                AND order_type = ?
                AND state IN ('created','pending','cancelling')
            ORDER BY created_at DESC
            """
            return try await database.read { db in
                try TradeOrder.fetchAll(db, sql: sql, arguments: [walletID, type.rawValue])
            }
        }
        
        func openOrdersCount(
            walletID: String,
            type: TradeOrder.OrderType,
        ) async throws -> Int {
            let sql = """
            SELECT COUNT(*)
            FROM orders
            WHERE wallet_id = ?
                AND order_type = ?
                AND state IN ('created','pending','cancelling')
            """
            return try await database.read { db in
                try Int.fetchOne(db, sql: sql, arguments: [walletID, type.rawValue]) ?? 0
            }
        }
        
        func openOrderIDs(walletID: String) async throws -> [String] {
            let sql = """
            SELECT order_id
            FROM orders
            WHERE wallet_id = ?
                AND state IN ('created','pending','cancelling')
            """
            return try await database.read { db in
                try String.fetchAll(db, sql: sql, arguments: [walletID])
            }
        }
        
        func save(
            orders: [TradeOrder],
            alongsideTransaction change: (@Sendable (GRDB.Database) throws -> Void)?,
        ) async throws {
            try await database.write { db in
                for order in orders {
                    try order.save(db)
                }
                try change?(db)
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Web3Store.Orders.didSaveNotification,
                    object: self,
                    userInfo: [Web3Store.Orders.ordersUserInfoKey: orders],
                )
            }
        }
        
        func deleteAll() async throws {
            try await database.write { db in
                try db.execute(sql: "DELETE FROM orders")
            }
        }
        
    }
    
    struct Outputs: Sendable {
        
        let database: ManagedDatabaseExecutor
        
        static func availableBalance(
            address: String,
            assetID: String,
            in db: GRDB.Database,
        ) throws -> String {
            let unspentAmounts = try String.fetchAll(
                db,
                sql: "SELECT amount FROM outputs WHERE address = ? AND asset_id = ? AND status IN (?,?)",
                arguments: [
                    address,
                    assetID,
                    Web3Output.Status.unspent.rawValue,
                    Web3Output.Status.pending.rawValue,
                ],
            )
            let total: Decimal = unspentAmounts
                .compactMap { amount in
                    Decimal(string: amount, locale: .enUSPOSIX)
                }
                .reduce(0, +)
            return TokenAmountFormatter.string(from: total)
        }
        
        static func sign(
            outputIDs: [String],
            save changeOutput: Web3Output?,
            in db: GRDB.Database,
        ) throws {
            if !outputIDs.isEmpty {
                try db.execute(literal: "UPDATE outputs SET status = 'signed' WHERE output_id IN \(outputIDs)")
            }
            try changeOutput?.save(db)
        }
        
        static func delete(
            id: String,
            in db: GRDB.Database,
        ) throws {
            try db.execute(sql: "DELETE FROM outputs WHERE output_id = ?", arguments: [id])
        }
        
        func outputs(token: Web3Token?) async throws -> [Web3Output] {
            try await database.read { db in
                if let token {
                    return try Web3Output.fetchAll(
                        db,
                        sql: """
                        SELECT o.*
                        FROM outputs o
                            INNER JOIN addresses a ON o.address = a.destination
                        WHERE a.wallet_id = ? AND a.chain_id = ? AND o.asset_id = ?
                        ORDER BY o.created_at ASC
                        """,
                        arguments: [token.walletID, token.chainID, token.assetID],
                    )
                } else {
                    return try Web3Output.fetchAll(
                        db,
                        sql: "SELECT * FROM outputs ORDER BY created_at ASC",
                    )
                }
            }
        }
        
        func outputs(ids: [String]) async throws -> [Web3Output] {
            guard !ids.isEmpty else {
                return []
            }
            return try await database.read { db in
                let query: GRDB.SQL = """
                SELECT *
                FROM outputs
                WHERE output_id IN \(ids)
                ORDER BY created_at ASC
                """
                let (sql, arguments) = try query.build(db)
                return try Web3Output.fetchAll(db, sql: sql, arguments: arguments)
            }
        }
        
        func outputs(
            address: String,
            assetID: String,
            status: Set<Web3Output.Status>,
        ) async throws -> [Web3Output] {
            guard !status.isEmpty else {
                return []
            }
            let statusValues = status.map(\.rawValue)
            return try await database.read { db in
                let query: GRDB.SQL = """
                SELECT *
                FROM outputs
                WHERE address = \(address) AND asset_id = \(assetID) AND status IN \(statusValues)
                ORDER BY created_at ASC
                """
                let (sql, arguments) = try query.build(db)
                return try Web3Output.fetchAll(db, sql: sql, arguments: arguments)
            }
        }
        
        func isOutputAvailable(id: String) async throws -> Bool {
            try await database.read { db in
                let value = try String.fetchOne(
                    db,
                    sql: "SELECT status FROM outputs WHERE output_id = ?",
                    arguments: [id],
                )
                guard let value, let status = Web3Output.Status(rawValue: value) else {
                    return false
                }
                switch status {
                case .pending, .unspent:
                    return true
                case .signed:
                    return false
                }
            }
        }
        
        func replaceUnspentOutputs(
            walletID: String,
            address: String,
            assetID: String,
            outputs: [Web3Output],
        ) async throws {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM outputs WHERE address = ? AND asset_id = ? AND status = ?",
                    arguments: [address, assetID, Web3Output.Status.unspent.rawValue],
                )
                let signedOutputIDs: Set<String>
                if outputs.isEmpty {
                    signedOutputIDs = []
                } else {
                    let outputIDs = outputs.map(\.id)
                    let query: GRDB.SQL = "SELECT output_id FROM outputs WHERE output_id IN \(outputIDs) AND status = 'signed'"
                    let (sql, arguments) = try query.build(db)
                    signedOutputIDs = try String.fetchSet(db, sql: sql, arguments: arguments)
                }
                for output in outputs where !signedOutputIDs.contains(output.id) {
                    try output.save(db)
                }
                try Web3Store.Tokens.updateAmountByOutputs(
                    walletID: walletID,
                    address: address,
                    assetID: assetID,
                    in: db,
                    postTokenChangeNotification: true,
                )
            }
        }
        
        func deleteAll() async throws {
            try await database.write { db in
                try db.execute(sql: "DELETE FROM outputs")
            }
        }
        
    }
    
}
