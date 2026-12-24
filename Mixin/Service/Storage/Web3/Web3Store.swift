import Foundation
import GRDB
import MixinClient

final class Web3Store: Sendable {
    
    static let schema = DatabaseSchema(
        tables: [
            "addresses": "address_id wallet_id path chain_id destination created_at",
            "chains": "chain_id name symbol icon_url threshold withdrawal_memo_possibility",
            "grdb_migrations": "identifier",
            "orders": "order_id wallet_id user_id pay_asset_id receive_asset_id pay_amount receive_amount pay_trace_id receive_trace_id state created_at order_type pending_amount filled_receive_amount expected_receive_amount expired_at",
            "outputs": "output_id asset_id transaction_hash output_index amount address pubkey_hex pubkey_type status created_at updated_at",
            "properties": "key value updated_at",
            "raw_transactions": "hash chain_id account nonce raw state created_at updated_at",
            "safe_wallets": "wallet_id name created_at updated_at role chain_id address uri",
            "tokens": "wallet_id asset_id chain_id name asset_key symbol icon_url precision kernel_asset_id amount price_usd change_usd level",
            "tokens_extra": "wallet_id asset_id hidden",
            "transactions": "transaction_hash chain_id address transaction_type status block_number fee senders receivers approvals send_asset_id receive_asset_id transaction_at created_at updated_at level sponsor_fee_asset_id sponsor_fee_amount",
            "wallets": "wallet_id category name created_at updated_at",
        ],
        indexes: [
            "index_orders_order_type_created_at",
            "index_orders_state_created_at",
            "index_transactions_address_transaction_at",
            "index_transactions_transaction_type_send_asset_id_receive_asset_id_transaction_at_level",
        ],
    )
    
    static let descriptor = ManagedDatabaseDescriptor(
        label: "Web3",
        fileName: "web3.db",
        foreignKeysEnabled: false,
        makeMigrator: { Web3Store.makeMigrator() },
        prepareDatabase: nil,
    )
    
    let wallets: Wallets
    let safeWallets: SafeWallets
    let addresses: Addresses
    let chains: Chains
    let tokens: Tokens
    let transactions: Transactions
    let rawTransactions: RawTransactions
    let orders: Orders
    let outputs: Outputs
    let properties: Properties
    
    private let client: MixinClient
    private let database: ManagedDatabaseExecutor
    
    init(client: MixinClient) {
        let database = ManagedDatabaseExecutor(client: client, descriptor: Self.descriptor)
        self.client = client
        self.database = database
        self.wallets = Wallets(database: database)
        self.safeWallets = SafeWallets(database: database)
        self.addresses = Addresses(database: database)
        self.chains = Chains(database: database)
        self.tokens = Tokens(database: database)
        self.transactions = Transactions(database: database)
        self.rawTransactions = RawTransactions(database: database)
        self.orders = Orders(database: database)
        self.outputs = Outputs(database: database)
        self.properties = Properties(database: database)
    }
    
    static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        
        migrator.registerMigration("create_table") { db in
            let sqls = [
                """
                CREATE TABLE IF NOT EXISTS `wallets` (
                    `wallet_id`     TEXT NOT NULL,
                    `category`      TEXT NOT NULL,
                    `name`          TEXT NOT NULL,
                    `created_at`    TEXT NOT NULL,
                    `updated_at`    TEXT NOT NULL,
                    PRIMARY KEY(wallet_id)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS `addresses` (
                    `address_id`    TEXT NOT NULL,
                    `wallet_id`     TEXT NOT NULL,
                    `path`          TEXT,
                    `chain_id`      TEXT NOT NULL,
                    `destination`   TEXT NOT NULL,
                    `created_at`    TEXT NOT NULL,
                    PRIMARY KEY(address_id)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS `tokens` (
                    `wallet_id`         TEXT NOT NULL,
                    `asset_id`          TEXT NOT NULL,
                    `chain_id`          TEXT NOT NULL,
                    `name`              TEXT NOT NULL,
                    `asset_key`         TEXT NOT NULL,
                    `symbol`            TEXT NOT NULL,
                    `icon_url`          TEXT NOT NULL,
                    `precision`         INTEGER NOT NULL,
                    `kernel_asset_id`   TEXT NOT NULL,
                    `amount`            TEXT NOT NULL,
                    `price_usd`         TEXT NOT NULL,
                    `change_usd`        TEXT NOT NULL,
                    PRIMARY KEY(`wallet_id`, `asset_id`)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS `chains` (
                    `chain_id`  TEXT NOT NULL,
                    `name`      TEXT NOT NULL,
                    `symbol`    TEXT NOT NULL,
                    `icon_url`  TEXT NOT NULL,
                    `threshold` INTEGER NOT NULL,
                    `withdrawal_memo_possibility` TEXT NOT NULL DEFAULT 'possible',
                    PRIMARY KEY(`chain_id`)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS `tokens_extra` (
                  `wallet_id`   TEXT NOT NULL,
                  `asset_id`    TEXT NOT NULL,
                  `hidden`      INTEGER,
                  PRIMARY KEY(`wallet_id`, `asset_id`)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS properties (
                    key         TEXT NOT NULL, 
                    value       TEXT NOT NULL, 
                    updated_at  TEXT NOT NULL, 
                    PRIMARY KEY(key)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS raw_transactions (
                    `hash`          TEXT NOT NULL,
                    `chain_id`      TEXT NOT NULL,
                    `account`       TEXT NOT NULL,
                    `nonce`         TEXT NOT NULL,
                    `raw`           TEXT NOT NULL,
                    `state`         TEXT NOT NULL,
                    `created_at`    TEXT NOT NULL,
                    `updated_at`    TEXT NOT NULL,
                    PRIMARY KEY(`hash`)
                )
                """,
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("transactions") { db in
            let sqls = [
                "DROP TABLE IF EXISTS transactions",
                "DELETE FROM properties",
                """
                CREATE TABLE IF NOT EXISTS `transactions` (
                    `transaction_hash`  TEXT NOT NULL,
                    `chain_id`          TEXT NOT NULL,
                    `address`           TEXT NOT NULL,
                    `transaction_type`  TEXT NOT NULL,
                    `status`            TEXT NOT NULL,
                    `block_number`      INTEGER NOT NULL,
                    `fee`               TEXT NOT NULL,
                    `senders`           TEXT,
                    `receivers`         TEXT,
                    `approvals`         TEXT,
                    `send_asset_id`     TEXT,
                    `receive_asset_id`  TEXT,
                    `transaction_at`    TEXT NOT NULL,
                    `created_at`        TEXT NOT NULL,
                    `updated_at`        TEXT NOT NULL,
                    PRIMARY KEY(`transaction_hash`, `chain_id`, `address`)
                )
                """,
                "CREATE INDEX IF NOT EXISTS `index_transactions_address_transaction_at` ON `transactions` (`address`, `transaction_at`)",
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("reputations") { db in
            var sqls: [String] = []
            
            let tokenColumnNames = try db.columns(in: "tokens").map(\.name)
            if !tokenColumnNames.contains("level") {
                // Web3Reputation.Level.verified == 11
                sqls.append("ALTER TABLE tokens ADD COLUMN level INTEGER NOT NULL DEFAULT 11")
            }
            
            let transactionColumnNames = try db.columns(in: "transactions").map(\.name)
            if !transactionColumnNames.contains("level") {
                // Web3Reputation.Level.unknown == 10
                sqls.append("ALTER TABLE transactions ADD COLUMN level INTEGER NOT NULL DEFAULT 10")
            }
            
            sqls.append(contentsOf: [
                "DELETE FROM properties",
                "DROP INDEX IF EXISTS `index_transactions_transaction_type_send_asset_id_receive_asset_id_transaction_at`",
                "CREATE INDEX IF NOT EXISTS `index_transactions_transaction_type_send_asset_id_receive_asset_id_transaction_at_level` ON `transactions` (`transaction_type`, `send_asset_id`, `receive_asset_id`, `transaction_at`, `level`)",
            ])
            
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("reputations_2") { db in
            let sqls = [
                "DELETE FROM properties",
                "DELETE FROM tokens_extra",
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("import_wallet") { db in
            let addressColumnNames = try db.columns(in: "addresses").map(\.name)
            if !addressColumnNames.contains("path") {
                try db.execute(sql: "ALTER TABLE addresses ADD COLUMN path TEXT")
            }
        }
        
        migrator.registerMigration("swap_orders") { db in
            try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS `orders` (
                `order_id` TEXT NOT NULL,
                `wallet_id` TEXT NOT NULL,
                `user_id` TEXT NOT NULL,
                `pay_asset_id` TEXT NOT NULL,
                `receive_asset_id` TEXT NOT NULL,
                `pay_amount` TEXT NOT NULL,
                `receive_amount` TEXT,
                `pay_trace_id` TEXT,
                `receive_trace_id` TEXT,
                `state` TEXT NOT NULL,
                `created_at` TEXT NOT NULL,
                `order_type` TEXT NOT NULL,
                `pending_amount` TEXT,
                `filled_receive_amount` TEXT,
                `expected_receive_amount` TEXT,
                `expired_at` TEXT,
                PRIMARY KEY(`order_id`)
            )
            """)
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS `index_orders_state_created_at` ON `orders` (`state`, `created_at`)")
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS `index_orders_order_type_created_at` ON `orders` (`order_type`, `created_at`)")
        }
        
        migrator.registerMigration("safe_wallets") { db in
            try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS safe_wallets (
                wallet_id       TEXT NOT NULL,
                name            TEXT NOT NULL,
                created_at      TEXT NOT NULL,
                updated_at      TEXT NOT NULL,
                role            TEXT NOT NULL,
                chain_id        TEXT NOT NULL,
                address         TEXT NOT NULL,
                uri             TEXT NOT NULL,
                PRIMARY KEY(wallet_id)
            )
            """)
        }
        
        migrator.registerMigration("bitcoin") { db in
            try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS outputs(
                output_id           TEXT NOT NULL,
                asset_id            TEXT NOT NULL,
                transaction_hash    TEXT NOT NULL,
                output_index        INTEGER NOT NULL,
                amount              TEXT NOT NULL,
                address             TEXT NOT NULL,
                pubkey_hex          TEXT NOT NULL,
                pubkey_type         TEXT NOT NULL,
                status              TEXT NOT NULL,
                created_at          TEXT NOT NULL,
                updated_at          TEXT NOT NULL,
                PRIMARY KEY(output_id)
            )
            """)
        }
        
        migrator.registerMigration("gasless") { db in
            let transactionColumnNames = try db.columns(in: "transactions").map(\.name)
            if !transactionColumnNames.contains("sponsor_fee_asset_id") {
                try db.execute(sql: "ALTER TABLE transactions ADD COLUMN sponsor_fee_asset_id TEXT")
            }
            if !transactionColumnNames.contains("sponsor_fee_amount") {
                try db.execute(sql: "ALTER TABLE transactions ADD COLUMN sponsor_fee_amount TEXT")
            }
        }
        
        return migrator
    }
    
    func read<T: Sendable>(
        _ reader: @Sendable (GRDB.Database) throws -> T,
    ) async throws -> T {
        try await database.read(reader)
    }
    
    func write<T: Sendable>(
        _ updates: @Sendable (GRDB.Database) throws -> T,
    ) async throws -> T {
        try await database.write(updates)
    }
    
    func needsUpgrade() async throws(MixinClientError) -> Bool {
        try await client.needsManagedDatabaseUpgrade(Self.descriptor)
    }
    
    func upgrade() async throws(MixinClientError) {
        try await client.upgradeManagedDatabase(Self.descriptor)
    }
    
    func reset() async throws {
        try await client.resetManagedDatabase(Self.descriptor)
    }
    
}

extension Web3Store {
    
    struct Chains: Sendable {
        
        let database: ManagedDatabaseExecutor
        
        func chain(chainID: String) async throws -> MixinStorage.Chain? {
            try await database.read { db in
                try MixinStorage.Chain.fetchOne(
                    db,
                    sql: "SELECT * FROM chains WHERE chain_id = ?",
                    arguments: [chainID],
                )
            }
        }
        
        func chains(chainIDs: [String]) async throws -> [String: MixinStorage.Chain] {
            guard !chainIDs.isEmpty else {
                return [:]
            }
            return try await database.read { db in
                let query: GRDB.SQL = "SELECT * FROM chains WHERE chain_id IN \(chainIDs)"
                let (sql, arguments) = try query.build(db)
                let chains = try MixinStorage.Chain.fetchAll(db, sql: sql, arguments: arguments)
                return chains.reduce(into: [:]) { result, chain in
                    result[chain.chainID] = chain
                }
            }
        }
        
        func save(_ chains: [MixinStorage.Chain]) async throws {
            guard !chains.isEmpty else {
                return
            }
            try await database.write { db in
                for chain in chains {
                    try chain.save(db)
                }
            }
        }
        
    }
    
    struct Properties: Sendable {
        
        let database: ManagedDatabaseExecutor
        
        static func setTransactionOffset(
            _ transactionOffset: String,
            forAddress address: String,
            in db: GRDB.Database,
        ) throws {
            let property = MixinStorage.Property(
                key: address,
                value: transactionOffset,
                updatedAt: DateFormatter.iso8601Full.string(from: Date()),
            )
            try property.save(db)
        }
        
        static func deleteTransactionOffset(
            addresses: [String],
            in db: GRDB.Database,
        ) throws {
            guard !addresses.isEmpty else {
                return
            }
            try db.execute(literal: "DELETE FROM properties WHERE key IN \(addresses)")
        }
        
        static func setOrderOffset(
            _ orderOffset: String,
            forWalletWithID walletID: String,
            in db: GRDB.Database,
        ) throws {
            let property = MixinStorage.Property(
                key: orderOffsetKey(walletID: walletID),
                value: orderOffset,
                updatedAt: DateFormatter.iso8601Full.string(from: Date()),
            )
            try property.save(db)
        }
        
        func transactionOffset(address: String) async throws -> String? {
            try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT value FROM properties WHERE key = ?",
                    arguments: [address],
                )
            }
        }
        
        func deleteTransactionOffset(addresses: [String]) async throws {
            guard !addresses.isEmpty else {
                return
            }
            try await database.write { db in
                try Self.deleteTransactionOffset(addresses: addresses, in: db)
            }
        }
        
        func orderOffset(walletID: String) async throws -> String? {
            let key = Self.orderOffsetKey(walletID: walletID)
            return try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT value FROM properties WHERE key = ?",
                    arguments: [key],
                )
            }
        }
        
        func deleteAllOrderOffsets() async throws {
            let prefix = Self.orderOffsetKey(walletID: "%")
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM properties WHERE key LIKE ?",
                    arguments: [prefix],
                )
            }
        }
        
        private static func orderOffsetKey(walletID: String) -> String {
            "order_offset_" + walletID
        }
        
    }
    
}
