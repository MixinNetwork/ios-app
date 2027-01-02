import Foundation
import GRDB
import MixinClient

final class PerpsStore: Sendable {
    
    static let schema = DatabaseSchema(
        tables: [
            "favorites": "market_id is_favored created_at",
            "grdb_migrations": "identifier",
            "market_categories": "market_id category",
            "markets": "market_id display_symbol token_symbol quote_symbol mark_price leverage icon_url funding_rate min_amount max_amount last volume high low open change bid_price ask_price created_at updated_at category tags price_scale descriptions funding_interval_hours next_funding_at open_interest trade_volume_score_1d quantity_scale min_order_value fee_rate",
            "perps_orders": "order_id position_id market_id side order_type pay_amount status leverage quantity margin_amount fee_amount entry_price close_price realized_pnl roe net_realized_pnl net_roe profit_share_amount close_reason trigger_price created_at updated_at",
            "positions": "position_id market_id side quantity entry_price margin leverage state mark_price unrealized_pnl roe settle_asset_id open_pay_amount open_pay_asset_id bot_id wallet_id created_at updated_at take_profit_price stop_loss_price liquidation_price funding_amount max_decrease_margin",
        ],
        indexes: [
            "index_market_categories_category",
        ],
    )
    
    static let descriptor = ManagedDatabaseDescriptor(
        label: "Perps",
        fileName: "perps.db",
        foreignKeysEnabled: false,
        makeMigrator: { PerpsStore.makeMigrator() },
        prepareDatabase: nil,
    )
    
    let markets: Markets
    let positions: Positions
    let orders: Orders
    
    private let client: MixinClient
    private let database: ManagedDatabaseExecutor
    
    init(client: MixinClient) {
        let database = ManagedDatabaseExecutor(client: client, descriptor: Self.descriptor)
        self.client = client
        self.database = database
        self.markets = Markets(database: database)
        self.positions = Positions(database: database)
        self.orders = Orders(database: database)
    }
    
    static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        
        migrator.registerMigration("create_table") { db in
            let sqls = [
                """
                CREATE TABLE IF NOT EXISTS `markets` (
                    `market_id`         TEXT NOT NULL,
                    `display_symbol`    TEXT NOT NULL,
                    `token_symbol`      TEXT NOT NULL,
                    `quote_symbol`      TEXT NOT NULL,
                    `mark_price`        TEXT NOT NULL,
                    `leverage`          INTEGER NOT NULL,
                    `icon_url`          TEXT NOT NULL,
                    `funding_rate`      TEXT NOT NULL,
                    `min_amount`        TEXT NOT NULL,
                    `max_amount`        TEXT NOT NULL,
                    `last`              TEXT NOT NULL,
                    `volume`            TEXT NOT NULL,
                    `high`              TEXT NOT NULL,
                    `low`               TEXT NOT NULL,
                    `open`              TEXT NOT NULL,
                    `change`            TEXT NOT NULL,
                    `bid_price`         TEXT NOT NULL,
                    `ask_price`         TEXT NOT NULL,
                    `created_at`        TEXT NOT NULL,
                    `updated_at`        TEXT NOT NULL,
                    PRIMARY KEY(market_id)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS `positions` (
                    `position_id`       TEXT NOT NULL,
                    `market_id`         TEXT NOT NULL,
                    `side`              TEXT NOT NULL,
                    `quantity`          TEXT NOT NULL,
                    `entry_price`       TEXT NOT NULL,
                    `margin`            TEXT NOT NULL,
                    `leverage`          INTEGER NOT NULL,
                    `state`             TEXT NOT NULL,
                    `mark_price`        TEXT NOT NULL,
                    `unrealized_pnl`    TEXT NOT NULL,
                    `roe`               TEXT NOT NULL,
                    `settle_asset_id`   TEXT NOT NULL,
                    `open_pay_amount`   TEXT NOT NULL,
                    `open_pay_asset_id` TEXT NOT NULL,
                    `bot_id`            TEXT NOT NULL,
                    `wallet_id`         TEXT NOT NULL,
                    `created_at`        TEXT NOT NULL,
                    `updated_at`        TEXT NOT NULL,
                    PRIMARY KEY(`position_id`)
                )
                """,
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("market_category") { db in
            let columnNames = try db.columns(in: "markets").map(\.name)
            if !columnNames.contains("category") {
                try db.execute(sql: "ALTER TABLE markets ADD COLUMN category TEXT NOT NULL DEFAULT ''")
            }
            if !columnNames.contains("tags") {
                try db.execute(sql: "ALTER TABLE markets ADD COLUMN tags TEXT NOT NULL DEFAULT '[]'")
            }
        }
        
        migrator.registerMigration("auto_closing") { db in
            let columnNames = try db.columns(in: "positions").map(\.name)
            if !columnNames.contains("take_profit_price") {
                try db.execute(sql: "ALTER TABLE positions ADD COLUMN take_profit_price TEXT")
            }
            if !columnNames.contains("stop_loss_price") {
                try db.execute(sql: "ALTER TABLE positions ADD COLUMN stop_loss_price TEXT")
            }
            if !columnNames.contains("liquidation_price") {
                try db.execute(sql: "ALTER TABLE positions ADD COLUMN liquidation_price TEXT")
            }
        }
        
        migrator.registerMigration("price_scale") { db in
            let columnNames = try db.columns(in: "markets").map(\.name)
            if !columnNames.contains("price_scale") {
                try db.execute(sql: "ALTER TABLE markets ADD COLUMN price_scale INTEGER DEFAULT 2")
            }
        }
        
        migrator.registerMigration("market_description") { db in
            let columnNames = try db.columns(in: "markets").map(\.name)
            if !columnNames.contains("descriptions") {
                try db.execute(sql: "ALTER TABLE markets ADD COLUMN descriptions TEXT")
            }
        }
        
        migrator.registerMigration("market_favorite") { db in
            let sqls = [
                """
                CREATE TABLE IF NOT EXISTS `favorites` (
                    `market_id`     TEXT NOT NULL,
                    `is_favored`    INTEGER NOT NULL,
                    `created_at`    TEXT NOT NULL,
                    PRIMARY KEY(`market_id`)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS `market_categories` (
                    `market_id` TEXT NOT NULL,
                    `category`  INTEGER NOT NULL,
                    PRIMARY KEY(`market_id`, `category`)
                )
                """,
                "CREATE INDEX IF NOT EXISTS index_market_categories_category ON market_categories(category)",
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("fee") { db in
            let marketColumns = try db.columns(in: "markets").map(\.name)
            if !marketColumns.contains("funding_interval_hours") {
                try db.execute(sql: "ALTER TABLE `markets` ADD COLUMN `funding_interval_hours` INTEGER NOT NULL DEFAULT 0")
            }
            if !marketColumns.contains("next_funding_at") {
                try db.execute(sql: "ALTER TABLE `markets` ADD COLUMN `next_funding_at` TEXT NOT NULL DEFAULT ''")
            }
            if !marketColumns.contains("open_interest") {
                try db.execute(sql: "ALTER TABLE `markets` ADD COLUMN `open_interest` TEXT NOT NULL DEFAULT '0'")
            }
        }
        
        migrator.registerMigration("score") { db in
            let marketColumns = try db.columns(in: "markets").map(\.name)
            if !marketColumns.contains("trade_volume_score_1d") {
                try db.execute(sql: "DELETE FROM markets")
                try db.execute(sql: "ALTER TABLE `markets` ADD COLUMN `trade_volume_score_1d` INTEGER NOT NULL DEFAULT 0")
            }
        }
        
        migrator.registerMigration("reduce_position") { db in
            let marketColumns = try db.columns(in: "markets").map(\.name)
            if !marketColumns.contains("quantity_scale") {
                try db.execute(sql: "ALTER TABLE markets ADD COLUMN quantity_scale INTEGER NOT NULL DEFAULT 0")
            }
            if !marketColumns.contains("min_order_value") {
                try db.execute(sql: "ALTER TABLE markets ADD COLUMN min_order_value TEXT NOT NULL DEFAULT '0'")
            }
        }
        
        migrator.registerMigration("margin_display") { db in
            try db.execute(sql: "DROP TABLE IF EXISTS perps_orders")
            try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS perps_orders (
                order_id             TEXT NOT NULL PRIMARY KEY,
                position_id          TEXT NOT NULL,
                market_id            TEXT NOT NULL,
                side                 TEXT NOT NULL,
                order_type           TEXT NOT NULL,
                pay_amount           TEXT NOT NULL,
                status               TEXT NOT NULL,
                leverage             INTEGER NOT NULL,
                quantity             TEXT NOT NULL,
                margin_amount        TEXT NOT NULL,
                fee_amount           TEXT NOT NULL,
                entry_price          TEXT NOT NULL,
                close_price          TEXT NOT NULL,
                realized_pnl         TEXT NOT NULL,
                roe                  TEXT NOT NULL,
                net_realized_pnl     TEXT NOT NULL,
                net_roe              TEXT NOT NULL,
                profit_share_amount  TEXT NOT NULL,
                close_reason         TEXT,
                trigger_price        TEXT,
                created_at           TEXT NOT NULL,
                updated_at           TEXT NOT NULL
            )
            """)
        }
        
        migrator.registerMigration("funding_payment") { db in
            let positionColumns = try db.columns(in: "positions").map(\.name)
            if !positionColumns.contains("funding_amount") {
                try db.execute(sql: "ALTER TABLE positions ADD COLUMN funding_amount TEXT NOT NULL DEFAULT ''")
            }
        }
        
        migrator.registerMigration("market_fee_rate") { db in
            let marketColumns = try db.columns(in: "markets").map(\.name)
            if !marketColumns.contains("fee_rate") {
                try db.execute(sql: "ALTER TABLE markets ADD COLUMN fee_rate TEXT NOT NULL DEFAULT ''")
            }
        }
        
        migrator.registerMigration("max_decrease_margin") { db in
            let positionColumns = try db.columns(in: "positions").map(\.name)
            if !positionColumns.contains("max_decrease_margin") {
                try db.execute(sql: "ALTER TABLE positions ADD COLUMN max_decrease_margin TEXT NOT NULL DEFAULT ''")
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
