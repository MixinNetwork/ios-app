import Foundation
import GRDB

public final class Web3TransactionDAO: Web3DAO {
    
    public enum UserInfoKey {
        public static let transactions = "s"
        public static let sponsorTxID = "stid"
    }
    
    public static let shared = Web3TransactionDAO()
    
    public static let transactionDidUpdateNotification = Notification.Name("one.mixin.services.Web3TransactionDAO.TransactionDidUpdate")
    
    public func transaction(hash: String, chainID: String, address: String) -> Web3Transaction? {
        let sql = "SELECT * FROM transactions WHERE transaction_hash = ? AND chain_id = ? AND address = ?"
        return db.select(with: sql, arguments: [hash, chainID, address])
    }
    
    public func transactions(
        walletID: String,
        assetID: String,
        limit: Int
    ) -> [Web3Transaction] {
        db.select(
            with: """
                SELECT txn.*
                FROM transactions txn
                    LEFT JOIN tokens t ON t.asset_id = :asset_id AND t.wallet_id = :wallet_id
                WHERE txn.address IN (SELECT DISTINCT destination FROM addresses WHERE wallet_id = :wallet_id)
                    AND (txn.send_asset_id = :asset_id OR txn.receive_asset_id = :asset_id)
                    AND (t.level < :unknown_level OR txn.level >= :unknown_level)
                ORDER BY txn.transaction_at DESC
                LIMIT :limit
            """,
            arguments: [
                "wallet_id": walletID,
                "asset_id": assetID,
                "unknown_level": Web3Reputation.Level.unknown.rawValue,
                "limit": limit
            ]
        )
    }
    
    public func pendingTransactions(walletID: String) -> [Web3Transaction] {
        let sql = """
        SELECT * from transactions txn
        WHERE txn.status = '\(Web3RawTransaction.State.pending.rawValue)'
            AND txn.address IN (SELECT DISTINCT destination FROM addresses WHERE wallet_id = ?)
        ORDER BY txn.transaction_at DESC
        """
        return db.select(with: sql, arguments: [walletID])
    }
    
    public func save(
        transactions: [Web3Transaction],
        alongsideTransaction change: ((GRDB.Database) throws -> Void)
    ) {
        guard !transactions.isEmpty else {
            return
        }
        db.write { db in
            try transactions.save(db)
            try change(db)
            db.afterNextTransaction { _ in
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: Self.transactionDidUpdateNotification,
                        object: self,
                        userInfo: [Self.UserInfoKey.transactions: transactions]
                    )
                }
            }
        }
    }
    
    public func setPendingTransactionStatus(
        hash: String,
        chainID: String,
        address: String,
        state: String,
    ) {
        db.write { db in
            let update: GRDB.SQL = """
            UPDATE transactions
            SET status = \(state)
            WHERE transaction_hash = \(hash)
                AND chain_id = \(chainID)
                AND address = \(address)
                AND status = \(Web3RawTransaction.State.pending.rawValue)
            """
            try db.execute(literal: update)
            
            let select: GRDB.SQL = """
            SELECT *
            FROM transactions
            WHERE transaction_hash = \(hash)
                AND chain_id = \(chainID)
                AND address = \(address)
            """
            let (sql, arguments) = try select.build(db)
            let transaction = try? Web3Transaction.fetchOne(db, sql: sql, arguments: arguments)
            
            if let transaction {
                db.afterNextTransaction { _ in
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(
                            name: Self.transactionDidUpdateNotification,
                            object: self,
                            userInfo: [Self.UserInfoKey.transactions: [transaction]]
                        )
                    }
                }
            }
        }
    }
    
    public func setTransactionStatusNotFound(
        hash: String,
        chainID: String,
        address: String,
        db: GRDB.Database
    ) throws {
        let update: GRDB.SQL = """
        UPDATE transactions
        SET status = \(Web3RawTransaction.State.notFound.rawValue)
        WHERE transaction_hash = \(hash)
            AND chain_id = \(chainID)
            AND address = \(address)
            AND status = \(Web3RawTransaction.State.pending.rawValue)
        """
        try db.execute(literal: update)
        
        let select: GRDB.SQL = """
        SELECT *
        FROM transactions
        WHERE transaction_hash = \(hash)
            AND chain_id = \(chainID)
            AND address = \(address)
        """
        let (sql, arguments) = try select.build(db)
        let transaction = try? Web3Transaction.fetchOne(db, sql: sql, arguments: arguments)
        
        if let transaction {
            db.afterNextTransaction { _ in
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: Self.transactionDidUpdateNotification,
                        object: self,
                        userInfo: [Self.UserInfoKey.transactions: [transaction]]
                    )
                }
            }
        }
    }
    
    public func updateGaslessSponsorTransaction(
        sponsorTxID: String,
        chainID: String,
        address: String,
        broadcastTxHash: String,
        alongsideTransaction change: ((GRDB.Database) throws -> Void),
    ) {
        db.write { db in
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
                    ]
                )
            }
            let transaction = try Web3Transaction.fetchOne(
                db,
                sql: "SELECT * FROM transactions WHERE transaction_hash = ?",
                arguments: [broadcastTxHash],
            )
            try change(db)
            db.afterNextTransaction { _ in
                var userInfo: [String: Any] = [
                    UserInfoKey.sponsorTxID: sponsorTxID,
                ]
                if let transaction {
                    userInfo[Self.UserInfoKey.transactions] = [transaction]
                }
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: Self.transactionDidUpdateNotification,
                        object: self,
                        userInfo: userInfo,
                    )
                }
            }
        }
    }
    
    public func deleteAll() {
        db.execute(sql: "DELETE FROM transactions")
    }
    
}

extension Web3TransactionDAO {
    
    public enum Offset: CustomDebugStringConvertible {
        
        case before(offset: Web3Transaction, includesOffset: Bool)
        case after(offset: Web3Transaction, includesOffset: Bool)
        
        public var debugDescription: String {
            switch self {
            case .before(let offset, let includesOffset):
                "<Offset before: \(offset), include: \(includesOffset)>"
            case .after(let offset, let includesOffset):
                "<Offset after: \(offset), include: \(includesOffset)>"
            }
        }
        
    }
    
    // The returned data will be ordered according to its display sequence.
    // For example, when requesting `newest`, the first item will be the most recent;
    // When requesting `biggestAmount`, the first item will have the largest amount.
    public func transactions(
        walletID: String,
        offset: Offset? = nil,
        filter: Web3Transaction.Filter,
        order: Web3Transaction.Order,
        limit: Int
    ) -> [Web3Transaction] {
        var query = GRDB.SQL(sql: "SELECT * from transactions txn\n")
        
        var conditions: [GRDB.SQL] = []
        if filter.addresses.isEmpty {
            conditions.append("txn.address IN (SELECT DISTINCT destination FROM addresses WHERE wallet_id = \(walletID))")
        }
        
        switch filter.type {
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
        
        if !filter.tokens.isEmpty {
            let assetIDs = filter.tokens.map(\.assetID)
            let assetConditions: [GRDB.SQL] = [
                "txn.send_asset_id IN \(assetIDs)",
                "txn.receive_asset_id IN \(assetIDs)",
            ]
            conditions.append("\(assetConditions.joined(operator: .or))")
        }
        
        if filter.reputationOptions.isEmpty {
            conditions.append("txn.level >= 10")
        }
        
        if !filter.addresses.isEmpty {
            let evmChainIDs = Array(ChainID.evmChainIDs)
            var recipientConditions: [GRDB.SQL] = []
            for address in filter.addresses {
                let isEVM = ChainID.evmChainIDs.contains(address.chainId)
                let ownerChain: GRDB.SQL = if isEVM {
                    "a.chain_id IN \(evmChainIDs)"
                } else {
                    "a.chain_id = txn.chain_id"
                }
                let ownerDestination: GRDB.SQL = if isEVM {
                    "a.destination = txn.address COLLATE NOCASE"
                } else {
                    "a.destination = txn.address COLLATE BINARY"
                }
                let endpointCondition: GRDB.SQL = if !address.tag.isEmpty {
                    "0"
                } else {
                    "(\(address.jsonEndpointSQL(column: "txn.senders", field: "from")) OR \(address.jsonEndpointSQL(column: "txn.receivers", field: "to")) OR \(address.jsonEndpointSQL(column: "txn.approvals", field: "to")))"
                }
                recipientConditions.append(
                    "(txn.chain_id = \(address.chainId) AND EXISTS (SELECT 1 FROM addresses a WHERE a.wallet_id = \(walletID) AND \(ownerChain) AND \(ownerDestination)) AND \(endpointCondition))"
                )
            }
            conditions.append("(\(recipientConditions.joined(operator: .or)))")
        }
        
        if let startDate = filter.startDate?.toUTCString() {
            conditions.append("txn.transaction_at >= \(startDate)")
        }
        if let endDate = filter.endDate?.toUTCString() {
            conditions.append("txn.transaction_at <= \(endDate)")
        }
        
        if let offset {
            switch (order, offset) {
            case let (.oldest, .after(offset, includesOffset)), let (.newest, .before(offset, includesOffset)):
                if includesOffset {
                    conditions.append("txn.transaction_at >= \(offset.transactionAt)")
                } else {
                    conditions.append("txn.transaction_at > \(offset.transactionAt)")
                }
            case let (.oldest, .before(offset, includesOffset)), let (.newest, .after(offset, includesOffset)):
                if includesOffset {
                    conditions.append("txn.transaction_at <= \(offset.transactionAt)")
                } else {
                    conditions.append("txn.transaction_at < \(offset.transactionAt)")
                }
            }
        }
        if !conditions.isEmpty {
            query.append(literal: "WHERE \(conditions.joined(operator: .and))\n")
        }
        
        let reverseResults: Bool
        switch (order, offset) {
        case (.newest, .after), (.newest, .none):
            query.append(sql: "ORDER BY txn.transaction_at DESC")
            reverseResults = false
        case (.newest, .before):
            query.append(sql: "ORDER BY txn.transaction_at ASC")
            reverseResults = true
        case (.oldest, .after), (.oldest, .none):
            query.append(sql: "ORDER BY txn.transaction_at ASC")
            reverseResults = false
        case (.oldest, .before):
            query.append(sql: "ORDER BY txn.transaction_at DESC")
            reverseResults = true
        }
        
        query.append(literal: "\nLIMIT \(limit)")
        
        let results: [Web3Transaction] = db.select(with: query)
        if reverseResults {
            return results.reversed()
        } else {
            return results
        }
    }
    
}
