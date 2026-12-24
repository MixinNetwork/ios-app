import Foundation
import GRDB
import MixinFoundation

extension UserStore {
    
    static func makeMigrator(isFTSInitialized: @escaping @Sendable () -> Bool) -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        
        migrator.registerMigration("wcdb") { db in
            let localVersion = try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
            guard localVersion > 0 else {
                return
            }
            if localVersion < 8 {
                try db.execute(sql: "DROP TABLE IF EXISTS sent_sender_keys")
                try db.execute(sql: "DROP INDEX IF EXISTS jobs_next_indexs")
            }
            if localVersion < 9 {
                try db.execute(sql: "DROP TABLE IF EXISTS resend_messages")
            }
            if try db.tableExists("participant_session") && localVersion < 11 {
                try db.execute(sql: "DELETE FROM participant_session WHERE ifnull(session_id,'') == ''")
            }
            if localVersion < 15 {
                try db.execute(sql: "DROP TRIGGER IF EXISTS conversation_unseen_message_count_insert")
            }
            if localVersion < 18 {
                try db.execute(sql: "DROP INDEX IF EXISTS jobs_next_indexs")
            }
        }
        
        migrator.registerMigration("create_table") { db in
            try db.migrateLegacyTable(
                "addresses",
                columns: [
                    ("type", "TEXT NOT NULL"),
                    ("address_id", "TEXT PRIMARY KEY"),
                    ("asset_id", "TEXT NOT NULL"),
                    ("destination", "TEXT NOT NULL"),
                    ("label", "TEXT NOT NULL"),
                    ("tag", "TEXT"),
                    ("fee", "TEXT NOT NULL"),
                    ("dust", "TEXT"),
                    ("updated_at", "TEXT NOT NULL"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "albums",
                columns: [
                    ("album_id", "TEXT PRIMARY KEY"),
                    ("name", "TEXT NOT NULL"),
                    ("icon_url", "TEXT NOT NULL"),
                    ("created_at", "TEXT NOT NULL"),
                    ("update_at", "TEXT NOT NULL"),
                    ("user_id", "TEXT NOT NULL"),
                    ("category", "TEXT NOT NULL"),
                    ("description", "TEXT NOT NULL"),
                    ("banner", "TEXT"),
                    ("ordered_at", "INTEGER NOT NULL DEFAULT 0"),
                    ("added", "INTEGER NOT NULL DEFAULT 0"),
                    ("is_verified", "INTEGER NOT NULL DEFAULT 0"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "apps",
                columns: [
                    ("app_id", "TEXT PRIMARY KEY"),
                    ("app_number", "TEXT NOT NULL"),
                    ("redirect_uri", "TEXT NOT NULL"),
                    ("name", "TEXT NOT NULL"),
                    ("category", "TEXT"),
                    ("icon_url", "TEXT NOT NULL"),
                    ("capabilites", "BLOB"),
                    ("resource_patterns", "BLOB"),
                    ("home_uri", "TEXT NOT NULL"),
                    ("creator_id", "TEXT NOT NULL"),
                    ("updated_at", "TEXT"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "assets",
                columns: [
                    ("asset_id", "TEXT PRIMARY KEY"),
                    ("type", "TEXT NOT NULL"),
                    ("symbol", "TEXT NOT NULL"),
                    ("name", "TEXT NOT NULL"),
                    ("icon_url", "TEXT NOT NULL"),
                    ("balance", "TEXT NOT NULL"),
                    ("destination", "TEXT"),
                    ("tag", "TEXT"),
                    ("price_btc", "TEXT NOT NULL"),
                    ("price_usd", "TEXT NOT NULL"),
                    ("change_usd", "TEXT NOT NULL"),
                    ("chain_id", "TEXT NOT NULL"),
                    ("confirmations", "INTEGER NOT NULL"),
                    ("asset_key", "TEXT"),
                    ("reserve", "TEXT"),
                    ("deposit_entries", "TEXT"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "circle_conversations",
                columns: [
                    ("circle_id", "TEXT NOT NULL"),
                    ("conversation_id", "TEXT NOT NULL"),
                    ("user_id", "TEXT"),
                    ("created_at", "TEXT NOT NULL"),
                    ("pin_time", "TEXT"),
                ],
                constraint: "PRIMARY KEY(conversation_id, circle_id)",
            )
            try db.migrateLegacyTable(
                "circles",
                columns: [
                    ("circle_id", "TEXT PRIMARY KEY"),
                    ("name", "TEXT NOT NULL"),
                    ("created_at", "TEXT NOT NULL"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "conversations",
                columns: [
                    ("conversation_id", "TEXT PRIMARY KEY"),
                    ("owner_id", "TEXT"),
                    ("category", "TEXT"),
                    ("name", "TEXT"),
                    ("icon_url", "TEXT"),
                    ("announcement", "TEXT"),
                    ("last_message_id", "TEXT"),
                    ("last_message_created_at", "TEXT"),
                    ("last_read_message_id", "TEXT"),
                    ("unseen_message_count", "INTEGER"),
                    ("status", "INTEGER NOT NULL"),
                    ("draft", "TEXT"),
                    ("mute_until", "TEXT"),
                    ("code_url", "TEXT"),
                    ("pin_time", "TEXT"),
                    ("expire_in", "INTEGER"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "favorite_apps",
                columns: [
                    ("user_id", "TEXT NOT NULL"),
                    ("app_id", "TEXT NOT NULL"),
                    ("created_at", "TEXT NOT NULL"),
                ],
                constraint: "PRIMARY KEY(user_id, app_id)",
            )
            try db.migrateLegacyTable(
                "jobs",
                columns: [
                    ("orderId", "INTEGER PRIMARY KEY AUTOINCREMENT"),
                    ("job_id", "TEXT NOT NULL"),
                    ("priority", "INTEGER NOT NULL"),
                    ("blaze_message", "BLOB"),
                    ("blaze_message_data", "BLOB"),
                    ("action", "TEXT NOT NULL"),
                    ("category", "TEXT"),
                    ("conversation_id", "TEXT"),
                    ("user_id", "TEXT"),
                    ("resend_message_id", "TEXT"),
                    ("message_id", "TEXT"),
                    ("status", "TEXT"),
                    ("session_id", "TEXT"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "message_mentions",
                columns: [
                    ("message_id", "TEXT PRIMARY KEY"),
                    ("conversation_id", "TEXT NOT NULL"),
                    ("mentions", "BLOB NOT NULL"),
                    ("has_read", "INTEGER NOT NULL"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "messages",
                columns: [
                    ("id", "TEXT PRIMARY KEY"),
                    ("conversation_id", "TEXT NOT NULL"),
                    ("user_id", "TEXT NOT NULL"),
                    ("category", "TEXT NOT NULL"),
                    ("content", "TEXT"),
                    ("media_url", "TEXT"),
                    ("media_mime_type", "TEXT"),
                    ("media_size", "INTEGER"),
                    ("media_duration", "INTEGER"),
                    ("media_width", "INTEGER"),
                    ("media_height", "INTEGER"),
                    ("media_hash", "TEXT"),
                    ("media_key", "BLOB"),
                    ("media_digest", "BLOB"),
                    ("media_status", "TEXT"),
                    ("media_waveform", "BLOB"),
                    ("thumb_image", "TEXT"),
                    ("thumb_url", "TEXT"),
                    ("status", "TEXT NOT NULL"),
                    ("action", "TEXT"),
                    ("participant_id", "TEXT"),
                    ("snapshot_id", "TEXT"),
                    ("name", "TEXT"),
                    ("sticker_id", "TEXT"),
                    ("shared_user_id", "TEXT"),
                    ("quote_message_id", "TEXT"),
                    ("quote_content", "BLOB"),
                    ("created_at", "TEXT NOT NULL"),
                    ("album_id", "TEXT"),
                    ("caption", "TEXT"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "messages_history",
                columns: [
                    ("message_id", "TEXT PRIMARY KEY"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "participant_session",
                columns: [
                    ("conversation_id", "TEXT NOT NULL"),
                    ("user_id", "TEXT NOT NULL"),
                    ("session_id", "TEXT NOT NULL"),
                    ("sent_to_server", "INTEGER"),
                    ("created_at", "TEXT NOT NULL"),
                    ("public_key", "TEXT"),
                ],
                constraint: "PRIMARY KEY(conversation_id, user_id, session_id)",
            )
            try db.migrateLegacyTable(
                "participants",
                columns: [
                    ("conversation_id", "TEXT NOT NULL"),
                    ("user_id", "TEXT NOT NULL"),
                    ("role", "TEXT NOT NULL"),
                    ("status", "INTEGER NOT NULL"),
                    ("created_at", "TEXT NOT NULL"),
                ],
                constraint: "PRIMARY KEY(conversation_id, user_id)",
            )
            try db.migrateLegacyTable(
                "resend_session_messages",
                columns: [
                    ("message_id", "TEXT NOT NULL"),
                    ("user_id", "TEXT NOT NULL"),
                    ("session_id", "TEXT NOT NULL"),
                    ("status", "INTEGER NOT NULL"),
                ],
                constraint: "PRIMARY KEY(message_id, user_id, session_id)",
            )
            try db.migrateLegacyTable(
                "snapshots",
                columns: [
                    ("snapshot_id", "TEXT PRIMARY KEY"),
                    ("type", "TEXT NOT NULL"),
                    ("asset_id", "TEXT NOT NULL"),
                    ("amount", "TEXT NOT NULL"),
                    ("opponent_id", "TEXT"),
                    ("transaction_hash", "TEXT"),
                    ("sender", "TEXT"),
                    ("receiver", "TEXT"),
                    ("memo", "TEXT"),
                    ("confirmations", "INTEGER"),
                    ("trace_id", "TEXT"),
                    ("created_at", "TEXT NOT NULL"),
                    ("snapshot_hash", "TEXT"),
                    ("opening_balance", "TEXT NOT NULL DEFAULT ''"),
                    ("closing_balance", "TEXT NOT NULL DEFAULT ''"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "sticker_relationships",
                columns: [
                    ("album_id", "TEXT NOT NULL"),
                    ("sticker_id", "TEXT NOT NULL"),
                    ("created_at", "TEXT NOT NULL"),
                ],
                constraint: "PRIMARY KEY(album_id, sticker_id)",
            )
            try db.migrateLegacyTable(
                "stickers",
                columns: [
                    ("sticker_id", "TEXT PRIMARY KEY"),
                    ("name", "TEXT NOT NULL"),
                    ("asset_url", "TEXT NOT NULL"),
                    ("asset_type", "TEXT NOT NULL"),
                    ("asset_width", "INTEGER NOT NULL"),
                    ("asset_height", "INTEGER NOT NULL"),
                    ("last_used_at", "TEXT"),
                    ("album_id", "TEXT"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "top_assets",
                columns: [
                    ("asset_id", "TEXT PRIMARY KEY"),
                    ("type", "TEXT NOT NULL"),
                    ("symbol", "TEXT NOT NULL"),
                    ("name", "TEXT NOT NULL"),
                    ("icon_url", "TEXT NOT NULL"),
                    ("balance", "TEXT NOT NULL"),
                    ("destination", "TEXT"),
                    ("tag", "TEXT"),
                    ("price_btc", "TEXT NOT NULL"),
                    ("price_usd", "TEXT NOT NULL"),
                    ("change_usd", "TEXT NOT NULL"),
                    ("chain_id", "TEXT NOT NULL"),
                    ("confirmations", "INTEGER NOT NULL"),
                    ("asset_key", "TEXT"),
                    ("reserve", "TEXT"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "traces",
                columns: [
                    ("trace_id", "TEXT PRIMARY KEY"),
                    ("asset_id", "TEXT NOT NULL"),
                    ("amount", "TEXT NOT NULL"),
                    ("opponent_id", "TEXT"),
                    ("destination", "TEXT"),
                    ("tag", "TEXT"),
                    ("snapshot_id", "TEXT"),
                    ("created_at", "TEXT NOT NULL"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "users",
                columns: [
                    ("user_id", "TEXT PRIMARY KEY"),
                    ("full_name", "TEXT"),
                    ("biography", "TEXT"),
                    ("identity_number", "TEXT NOT NULL"),
                    ("avatar_url", "TEXT"),
                    ("phone", "TEXT"),
                    ("is_verified", "INTEGER"),
                    ("mute_until", "TEXT"),
                    ("app_id", "TEXT"),
                    ("relationship", "TEXT NOT NULL"),
                    ("created_at", "TEXT"),
                    ("is_scam", "INTEGER"),
                ],
                constraint: nil,
            )
            let sqlStatements = [
                "CREATE INDEX IF NOT EXISTS conversations_indexs ON conversations(pin_time, last_message_created_at)",
                "CREATE UNIQUE INDEX IF NOT EXISTS jobs_index_id ON jobs(job_id)",
                "CREATE INDEX IF NOT EXISTS jobs_next_indexs ON jobs(category, priority DESC, orderId ASC)",
                "CREATE INDEX IF NOT EXISTS messages_page_indexs ON messages(conversation_id, created_at)",
                "CREATE INDEX IF NOT EXISTS index_messages_category ON messages(conversation_id, category)",
                "CREATE INDEX IF NOT EXISTS index_messages_quote ON messages(conversation_id, quote_message_id)",
                "CREATE INDEX IF NOT EXISTS index_messages_pick ON messages(conversation_id, status, user_id, created_at)",
                "CREATE INDEX IF NOT EXISTS message_mentions_conversation_indexs ON message_mentions(conversation_id, has_read)",
            ]
            for sql in sqlStatements {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("fts5_v3_2") { db in
            try db.execute(sql: "DROP TABLE IF EXISTS messages_fts")
            if !isFTSInitialized() {
                try db.execute(sql: "DROP TABLE IF EXISTS messages_fts_v3")
            }
            try db.create(virtualTable: "messages_fts_v3", ifNotExists: true, using: FTS5()) { t in
                t.tokenizer = MixinTokenizer.tokenizerDescriptor()
                t.column("conversation_id")
                t.column("user_id")
                t.column("id")
                t.column("content")
                t.column("created_at")
                t.column("reserved1")
                t.column("reserved2")
            }
        }
        
        migrator.registerMigration("index_optimization_1") { (db) in
            try db.execute(sql: "DROP INDEX IF EXISTS users_app_indexs")
            try db.execute(sql: "DROP INDEX IF EXISTS users_identity_number_indexs")
            
            try db.execute(sql: "DROP INDEX IF EXISTS messages_category_indexs")
            try db.execute(sql: "DROP INDEX IF EXISTS messages_pending_indexs")
            
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS index_messages_category ON messages(conversation_id, category)")
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS index_messages_quote ON messages(conversation_id, quote_message_id)")
        }
        
        migrator.registerMigration("transcript") { (db) in
            let sql = """
                CREATE TABLE IF NOT EXISTS transcript_messages(
                    transcript_id TEXT NOT NULL,
                    message_id TEXT NOT NULL,
                    user_id TEXT,
                    user_full_name TEXT,
                    category TEXT NOT NULL,
                    created_at TEXT NOT NULL,
                    content TEXT,
                    media_url TEXT,
                    media_name TEXT,
                    media_size INTEGER,
                    media_width INTEGER,
                    media_height INTEGER,
                    media_mime_type TEXT,
                    media_duration INTEGER,
                    media_status TEXT,
                    media_waveform BLOB,
                    thumb_image TEXT,
                    thumb_url TEXT,
                    media_key BLOB,
                    media_digest BLOB,
                    media_created_at TEXT,
                    sticker_id TEXT,
                    shared_user_id TEXT,
                    mentions TEXT,
                    quote_id TEXT,
                    quote_content TEXT,
                    caption TEXT,
                    PRIMARY KEY (transcript_id, message_id)
                )
            """
            try db.execute(sql: sql)
        }
        
        migrator.registerMigration("pin_messages") { db in
            let sql =  """
                CREATE TABLE IF NOT EXISTS pin_messages(
                    message_id TEXT NOT NULL,
                    conversation_id TEXT NOT NULL,
                    created_at TEXT NOT NULL,
                    PRIMARY KEY (message_id)
                )
            """
            try db.execute(sql: sql)
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS index_pin_messages_conversation_id ON pin_messages(conversation_id)")
        }
        
        migrator.registerMigration("encrypted_app_messages") { (db) in
            let infos = try db.columns(in: "participant_session")
            let columnNames = infos.map(\.name)
            if !columnNames.contains("public_key") {
                try db.execute(sql: "ALTER TABLE participant_session ADD COLUMN public_key TEXT")
            }
        }
        
        migrator.registerMigration("index_optimization_2") { (db) in
            try db.execute(sql: "DROP INDEX IF EXISTS messages_unread_indexs")
            try db.execute(sql: "DROP INDEX IF EXISTS messages_user_indexs")
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS index_messages_pick ON messages(conversation_id, status, user_id, created_at)")
        }
        
        migrator.registerMigration("stickers_store_1") { db in
            let albumInfos = try db.columns(in: "albums")
            let albumColumnNames = albumInfos.map(\.name)
            if !albumColumnNames.contains("banner") {
                try db.execute(sql: "ALTER TABLE albums ADD COLUMN banner TEXT")
            }
            if !albumColumnNames.contains("added") {
                try db.execute(sql: "ALTER TABLE albums ADD COLUMN added INTEGER NOT NULL DEFAULT 0")
                try db.execute(sql: "UPDATE albums SET added = 1")
            }
            if !albumColumnNames.contains("ordered_at") {
                try db.execute(sql: "ALTER TABLE albums ADD COLUMN ordered_at INTEGER NOT NULL DEFAULT 0")
                let ids = try String.fetchAll(db, sql: "SELECT album_id FROM albums ORDER BY update_at ASC")
                for (index, id) in ids.enumerated() {
                    try db.execute(
                        sql: "UPDATE albums SET ordered_at = ? WHERE album_id = ?",
                        arguments: [index, id],
                    )
                }
            }
            let messageInfos = try db.columns(in: "messages")
            if !messageInfos.map(\.name).contains("album_id") {
                try db.execute(sql: "ALTER TABLE messages ADD COLUMN album_id TEXT")
            }
            let stickerInfos = try db.columns(in: "stickers")
            if !stickerInfos.map(\.name).contains("album_id") {
                try db.execute(sql: "ALTER TABLE stickers ADD COLUMN album_id TEXT")
            }
        }
        
        migrator.registerMigration("properties") { db in
            try db.execute(sql: "CREATE TABLE IF NOT EXISTS properties (key TEXT NOT NULL, value TEXT NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY(key))")
        }
        
        migrator.registerMigration("albums") { db in
            let albumInfos = try db.columns(in: "albums")
            if !albumInfos.map(\.name).contains("is_verified") {
                try db.execute(sql: "ALTER TABLE albums ADD COLUMN is_verified INTEGER NOT NULL DEFAULT 0")
                try db.execute(sql: "UPDATE albums SET update_at = ''")
            }
        }
        
        migrator.registerMigration("expired_messages") { db in
            let sql =  """
                CREATE TABLE IF NOT EXISTS expired_messages(
                    message_id TEXT NOT NULL,
                    expire_in INTEGER NOT NULL,
                    expire_at INTEGER,
                    PRIMARY KEY (message_id)
                )
            """
            try db.execute(sql: sql)
            
            let conversations = try db.columns(in: "conversations")
            if !conversations.map(\.name).contains("expire_in") {
                try db.execute(sql: "ALTER TABLE conversations ADD COLUMN expire_in INTEGER")
            }
        }
        
        migrator.registerMigration("deposit_entries") { db in
            let assets = try db.columns(in: "assets")
            if !assets.map(\.name).contains("deposit_entries") {
                try db.execute(sql: "ALTER TABLE assets ADD COLUMN deposit_entries TEXT")
            }
        }
        
        migrator.registerMigration("deposit_entries_2") { db in
            let assetsColumns = try db.columns(in: "assets").map(\.name)
            if !assetsColumns.contains("destination") {
                try db.execute(sql: "ALTER TABLE assets ADD COLUMN destination TEXT")
            }
            if !assetsColumns.contains("tag") {
                try db.execute(sql: "ALTER TABLE assets ADD COLUMN tag TEXT")
            }
            
            let topAssetsColumns = try db.columns(in: "top_assets").map(\.name)
            if !topAssetsColumns.contains("destination") {
                try db.execute(sql: "ALTER TABLE top_assets ADD COLUMN destination TEXT")
            }
            if !topAssetsColumns.contains("tag") {
                try db.execute(sql: "ALTER TABLE top_assets ADD COLUMN tag TEXT")
            }
        }
        
        migrator.registerMigration("drop_drigger") { db in
            try db.execute(sql: "DROP TRIGGER IF EXISTS conversation_last_message_update")
            try db.execute(sql: "DROP TRIGGER IF EXISTS conversation_last_message_delete")
        }
        
        migrator.registerMigration("chains") { db in
            let sql =  """
                CREATE TABLE IF NOT EXISTS chains(
                    chain_id TEXT NOT NULL,
                    name TEXT NOT NULL,
                    symbol TEXT NOT NULL,
                    icon_url TEXT NOT NULL,
                    threshold INTEGER NOT NULL,
                    PRIMARY KEY (chain_id)
                )
            """
            try db.execute(sql: sql)
        }
        
        migrator.registerMigration("snapshot") { db in
            let columns = try db.columns(in: "snapshots").map(\.name)
            if !columns.contains("snapshot_hash") {
                try db.execute(sql: "ALTER TABLE snapshots ADD COLUMN snapshot_hash TEXT")
            }
            if !columns.contains("opening_balance") {
                try db.execute(sql: "ALTER TABLE snapshots ADD COLUMN opening_balance TEXT NOT NULL DEFAULT ''")
            }
            if !columns.contains("closing_balance") {
                try db.execute(sql: "ALTER TABLE snapshots ADD COLUMN closing_balance TEXT NOT NULL DEFAULT ''")
            }
        }
        
        migrator.registerMigration("conversation_created_at") { db in
            let columns = try db.columns(in: "conversations").map(\.name)
            if !columns.contains("created_at") {
                try db.execute(sql: "ALTER TABLE conversations ADD COLUMN created_at TEXT NOT NULL DEFAULT ''")
            }
        }
        
        migrator.registerMigration("deactivated_user") { db in
            let columns = try db.columns(in: "users").map(\.name)
            if !columns.contains("is_deactivated") {
                try db.execute(sql: "ALTER TABLE users ADD COLUMN is_deactivated INTEGER")
            }
        }
        
        migrator.registerMigration("withdrawal_memo") { db in
            let assetColumns = try db.columns(in: "assets").map(\.name)
            if !assetColumns.contains("withdrawal_memo_possibility") {
                try db.execute(sql: "ALTER TABLE assets ADD COLUMN withdrawal_memo_possibility TEXT")
            }
            
            let topAssetColumns = try db.columns(in: "top_assets").map(\.name)
            if !topAssetColumns.contains("withdrawal_memo_possibility") {
                try db.execute(sql: "ALTER TABLE top_assets ADD COLUMN withdrawal_memo_possibility TEXT")
            }
        }
        
        migrator.registerMigration("utxo") { db in
            let sqls = [
                """
                CREATE TABLE IF NOT EXISTS `outputs` (
                    `output_id` TEXT NOT NULL,
                    `transaction_hash` TEXT NOT NULL,
                    `output_index` INTEGER NOT NULL,
                    `asset` TEXT NOT NULL,
                    `amount` TEXT NOT NULL,
                    `mask` TEXT NOT NULL,
                    `keys` TEXT NOT NULL,
                    `receivers` TEXT NOT NULL,
                    `receivers_hash` TEXT NOT NULL,
                    `receivers_threshold` INTEGER NOT NULL,
                    `extra` TEXT NOT NULL,
                    `state` TEXT NOT NULL,
                    `created_at` TEXT NOT NULL,
                    `updated_at` TEXT NOT NULL,
                    `signed_by` TEXT NOT NULL,
                    `signed_at` TEXT NOT NULL,
                    `spent_at` TEXT NOT NULL,
                    `sequence`  INTEGER NOT NULL,
                    PRIMARY KEY(`output_id`)
                )
                """,
                
                """
                CREATE TABLE IF NOT EXISTS `tokens` (
                    `asset_id` TEXT NOT NULL,
                    `kernel_asset_id` TEXT NOT NULL,
                    `symbol` TEXT NOT NULL,
                    `name` TEXT NOT NULL,
                    `icon_url` TEXT NOT NULL,
                    `price_btc` TEXT NOT NULL,
                    `price_usd` TEXT NOT NULL,
                    `chain_id` TEXT NOT NULL,
                    `change_usd` TEXT NOT NULL,
                    `change_btc` TEXT NOT NULL,
                    `dust` TEXT NOT NULL,
                    `confirmations` INTEGER NOT NULL,
                    `asset_key` TEXT NOT NULL,
                    PRIMARY KEY(`asset_id`)
                )
                """,
                
                """
                CREATE TABLE IF NOT EXISTS `tokens_extra` (
                    `asset_id` TEXT NOT NULL,
                    `kernel_asset_id` TEXT NOT NULL,
                    `hidden` INTEGER,
                    `balance` TEXT,
                    `updated_at` TEXT NOT NULL,
                    PRIMARY KEY(`asset_id`)
                )
                """,
                
                """
                CREATE TABLE IF NOT EXISTS `safe_snapshots` (
                    `snapshot_id` TEXT NOT NULL,
                    `type` TEXT NOT NULL,
                    `asset_id` TEXT NOT NULL,
                    `amount` TEXT NOT NULL,
                    `user_id` TEXT NOT NULL,
                    `opponent_id` TEXT NOT NULL,
                    `memo` TEXT NOT NULL,
                    `transaction_hash` TEXT NOT NULL,
                    `created_at` TEXT NOT NULL,
                    `trace_id` TEXT,
                    `confirmations` INTEGER,
                    `opening_balance` TEXT,
                    `closing_balance` TEXT,
                    PRIMARY KEY(`snapshot_id`)
                )
                """,
                
                """
                CREATE TABLE IF NOT EXISTS `deposit_entries` (
                    `entry_id` TEXT NOT NULL,
                    `chain_id` TEXT NOT NULL,
                    `is_primary` INTEGER NOT NULL,
                    `members` TEXT NOT NULL,
                    `destination` TEXT NOT NULL,
                    `tag` TEXT,
                    `signature` TEXT NOT NULL,
                    `threshold` INTEGER NOT NULL,
                    PRIMARY KEY(`entry_id`)
                )
                """,
                
                """
                CREATE TABLE IF NOT EXISTS `raw_transactions` (
                    `request_id` TEXT NOT NULL,
                    `raw_transaction` TEXT NOT NULL,
                    `receiver_id` TEXT NOT NULL,
                    `created_at` TEXT NOT NULL,
                    PRIMARY KEY(`request_id`)
                )
                """,
                
                "CREATE UNIQUE INDEX IF NOT EXISTS `index_outputs_transaction_hash_output_index` ON `outputs` (`transaction_hash`, `output_index`)",
                "CREATE INDEX IF NOT EXISTS `index_tokens_kernel_asset_id` ON `tokens` (`kernel_asset_id`)",
                "CREATE INDEX IF NOT EXISTS `index_tokens_extra_kernel_asset_id` ON `tokens_extra` (`kernel_asset_id`)",
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
            
            let infos = try db.columns(in: "chains")
            let columnNames = infos.map(\.name)
            if !columnNames.contains("withdrawal_memo_possibility") {
                try db.execute(sql: "ALTER TABLE chains ADD COLUMN withdrawal_memo_possibility TEXT NOT NULL DEFAULT 'possible'")
            }
        }
        
        migrator.registerMigration("utxo_2") { db in
            let columns = try db.columns(in: "safe_snapshots").map(\.name)
            if !columns.contains("deposit") {
                try db.execute(sql: "ALTER TABLE safe_snapshots ADD COLUMN deposit TEXT")
            }
            if !columns.contains("withdrawal") {
                try db.execute(sql: "ALTER TABLE safe_snapshots ADD COLUMN withdrawal TEXT")
            }
            
            try db.execute(sql: "DROP INDEX IF EXISTS `index_outputs_asset_state_created_at`")
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS `index_outputs_asset_state_sequence` ON `outputs` (`asset`, `state`, `sequence`)")
        }
        
        migrator.registerMigration("utxo_3") { db in
            let columns = try db.columns(in: "raw_transactions").map(\.name)
            if !columns.contains("state") {
                try db.execute(sql: "ALTER TABLE `raw_transactions` ADD COLUMN `state` TEXT NOT NULL DEFAULT 'unspent'")
            }
            if !columns.contains("type") {
                try db.execute(sql: "ALTER TABLE `raw_transactions` ADD COLUMN `type` INTEGER NOT NULL DEFAULT 0")
            }
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS `index_raw_transactions_state_type` ON `raw_transactions` (`state`, `type`)")
        }
        
        migrator.registerMigration("inscription") { db in
            let outputsColumns = try db.columns(in: "outputs").map(\.name)
            if !outputsColumns.contains("inscription_hash") {
                try db.execute(sql: "ALTER TABLE `outputs` ADD COLUMN `inscription_hash` TEXT")
            }
            
            let tokensColumns = try db.columns(in: "tokens").map(\.name)
            if !tokensColumns.contains("collection_hash") {
                try db.execute(sql: "ALTER TABLE `tokens` ADD COLUMN `collection_hash` TEXT")
            }
            
            let snapshotColumns = try db.columns(in: "safe_snapshots").map(\.name)
            if !snapshotColumns.contains("inscription_hash") {
                try db.execute(sql: "ALTER TABLE `safe_snapshots` ADD COLUMN `inscription_hash` TEXT")
            }
            
            let sqls = [
                """
                CREATE TABLE IF NOT EXISTS `inscription_collections` (
                    `collection_hash` TEXT NOT NULL,
                    `supply` TEXT NOT NULL,
                    `unit` TEXT NOT NULL,
                    `symbol` TEXT NOT NULL,
                    `name` TEXT NOT NULL,
                    `icon_url` TEXT NOT NULL,
                    `created_at` TEXT NOT NULL,
                    `updated_at` TEXT NOT NULL,
                    PRIMARY KEY(`collection_hash`)
                )
                """,
                
                """
                CREATE TABLE IF NOT EXISTS `inscription_items` (
                    `inscription_hash` TEXT NOT NULL,
                    `collection_hash` TEXT NOT NULL,
                    `sequence` INTEGER NOT NULL,
                    `content_type` TEXT NOT NULL,
                    `content_url` TEXT NOT NULL,
                    `occupied_by` TEXT,
                    `occupied_at` TEXT,
                    `created_at` TEXT NOT NULL,
                    `updated_at` TEXT NOT NULL,
                    PRIMARY KEY(`inscription_hash`)
                )
                """,
                
                "CREATE INDEX IF NOT EXISTS `index_outputs_inscription_hash` ON `outputs` (`inscription_hash`) WHERE `inscription_hash` IS NOT NULL",
                "CREATE INDEX IF NOT EXISTS `index_tokens_collection_hash` ON `tokens` (`collection_hash`) WHERE `collection_hash` IS NOT NULL",
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("inscription_2") { db in
            let itemColumns = try db.columns(in: "inscription_items").map(\.name)
            if !itemColumns.contains("traits") {
                try db.execute(sql: "ALTER TABLE `inscription_items` ADD COLUMN `traits` TEXT")
            }
            if !itemColumns.contains("owner") {
                try db.execute(sql: "ALTER TABLE `inscription_items` ADD COLUMN `owner` TEXT")
            }
            
            let collectionColumns = try db.columns(in: "inscription_collections").map(\.name)
            if !collectionColumns.contains("description") {
                try db.execute(sql: "ALTER TABLE `inscription_collections` ADD COLUMN `description` TEXT")
            }
        }
        
        migrator.registerMigration("membership") { db in
            let itemColumns = try db.columns(in: "users").map(\.name)
            if !itemColumns.contains("membership") {
                try db.execute(sql: "ALTER TABLE `users` ADD COLUMN `membership` TEXT")
            }
        }
        
        migrator.registerMigration("market_2") { db in
            let sqls = [
                "DROP TABLE IF EXISTS `markets`",
                """
                CREATE TABLE IF NOT EXISTS `markets` (
                    `coin_id` TEXT NOT NULL,
                    `name` TEXT NOT NULL,
                    `symbol` TEXT NOT NULL,
                    `icon_url` TEXT NOT NULL,
                    `current_price` TEXT NOT NULL,
                    `market_cap` TEXT NOT NULL,
                    `market_cap_rank` TEXT NOT NULL,
                    `total_volume` TEXT NOT NULL,
                    `high_24h` TEXT NOT NULL,
                    `low_24h` TEXT NOT NULL,
                    `price_change_24h` TEXT NOT NULL,
                    `price_change_percentage_1h` TEXT NOT NULL,
                    `price_change_percentage_24h` TEXT NOT NULL,
                    `price_change_percentage_7d` TEXT NOT NULL,
                    `price_change_percentage_30d` TEXT NOT NULL,
                    `market_cap_change_24h` TEXT NOT NULL,
                    `market_cap_change_percentage_24h` TEXT NOT NULL,
                    `circulating_supply` TEXT NOT NULL,
                    `total_supply` TEXT NOT NULL,
                    `max_supply` TEXT NOT NULL,
                    `ath` TEXT NOT NULL,
                    `ath_change_percentage` TEXT NOT NULL,
                    `ath_date` TEXT NOT NULL,
                    `atl` TEXT NOT NULL,
                    `atl_change_percentage` TEXT NOT NULL,
                    `atl_date` TEXT NOT NULL,
                    `asset_ids` TEXT,
                    `sparkline_in_7d` TEXT NOT NULL,
                    `updated_at` TEXT NOT NULL,
                    PRIMARY KEY(`coin_id`)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS `market_ids` (
                    `coin_id` TEXT NOT NULL,
                    `asset_id` TEXT NOT NULL,
                    `created_at` TEXT NOT NULL,
                    PRIMARY KEY(`coin_id`, `asset_id`)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS `market_favored` (
                    `coin_id` TEXT NOT NULL,
                    `is_favored` INTEGER NOT NULL,
                    `created_at` TEXT NOT NULL,
                    PRIMARY KEY(`coin_id`)
                )
                """,
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("market_3") { db in
            let sqls = [
                "DROP TABLE IF EXISTS `history_prices`",
                """
                CREATE TABLE IF NOT EXISTS `history_prices` (
                    `coin_id` TEXT NOT NULL,
                    `type` TEXT NOT NULL,
                    `data` TEXT NOT NULL,
                    `updated_at` TEXT NOT NULL,
                    PRIMARY KEY(`coin_id`, `type`)
                )
                """,
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("index_optimization_safe_snapshots") { db in
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS index_safe_snapshots_created_at ON safe_snapshots(created_at)")
        }
        
        migrator.registerMigration("market_alerts") { db in
            let sqls = [
                """
                CREATE TABLE IF NOT EXISTS `market_cap_ranks` (
                    `coin_id` TEXT NOT NULL,
                    `market_cap_rank` TEXT NOT NULL,
                    `updated_at` TEXT NOT NULL,
                    PRIMARY KEY(`coin_id`)
                )
                """,
                """
                CREATE TABLE IF NOT EXISTS `market_alerts` (
                    `alert_id` TEXT NOT NULL,
                    `coin_id` TEXT NOT NULL,
                    `type` TEXT NOT NULL,
                    `frequency` TEXT NOT NULL,
                    `status` TEXT NOT NULL,
                    `value` TEXT NOT NULL,
                    `created_at` TEXT NOT NULL,
                    PRIMARY KEY(`alert_id`)
                )
                """
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("update_participant_session_bad_data") { db in
            let sql = """
            UPDATE participant_session SET sent_to_server = NULL
            WHERE conversation_id IN (
                SELECT conversation_id FROM participant_session 
                GROUP BY conversation_id 
                HAVING COUNT(conversation_id) > 384
            )
            """
            try db.execute(sql: sql)
        }
        
        migrator.registerMigration("market_24h") { db in
            let sql = "ALTER TABLE `markets` ADD COLUMN `sparkline_in_24h` TEXT NOT NULL DEFAULT ''"
            try db.execute(sql: sql)
        }
        
        migrator.registerMigration("addresses_chain") { db in
            let itemColumns = try db.columns(in: "addresses").map(\.name)
            if !itemColumns.contains("chain_id") {
                try db.execute(sql: "DELETE FROM `addresses`")
                try db.execute(sql: "ALTER TABLE `addresses` ADD COLUMN `chain_id` TEXT NOT NULL DEFAULT ''")
            }
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS `index_addresses_chain_id_updated_at` ON `addresses` (`chain_id`, `updated_at`)")
        }
        
        migrator.registerMigration("membership_orders_2") { db in
            let sqls = [
                "DROP TABLE IF EXISTS membership_orders",
                """
                CREATE TABLE IF NOT EXISTS `membership_orders` (
                    `order_id`          TEXT NOT NULL,
                    `category`          TEXT NOT NULL,
                    `amount`            TEXT NOT NULL,
                    `amount_actual`     TEXT NOT NULL,
                    `amount_original`   TEXT NOT NULL,
                    `after`             TEXT NOT NULL,
                    `before`            TEXT NOT NULL,
                    `created_at`        TEXT NOT NULL,
                    `fiat_order`        TEXT,
                    `stars`             INTEGER NOT NULL,
                    `payment_url`       TEXT,
                    `status`            TEXT NOT NULL,
                    PRIMARY KEY(order_id)
                )
                """,
                "CREATE INDEX IF NOT EXISTS index_membership_orders_created_at ON membership_orders(created_at)",
            ]
            for sql in sqls {
                try db.execute(sql: sql)
            }
        }
        
        migrator.registerMigration("tokens_precision") { db in
            let columns = try db.columns(in: "tokens").map(\.name)
            if !columns.contains("precision") {
                try db.execute(sql: "ALTER TABLE `tokens` ADD COLUMN `precision` INTEGER NOT NULL DEFAULT -1")
            }
        }
        
        migrator.registerMigration("deposit_entries_3") { db in
            let columns = try db.columns(in: "deposit_entries").map(\.name)
            let hasMinimum = columns.contains("minimum")
            let hasMaximum = columns.contains("maximum")
            if !hasMinimum || !hasMaximum {
                try db.execute(sql: "DELETE FROM `deposit_entries`")
                if !hasMinimum {
                    try db.execute(sql: "ALTER TABLE `deposit_entries` ADD COLUMN `minimum` TEXT NOT NULL")
                }
                if !hasMaximum {
                    try db.execute(sql: "ALTER TABLE `deposit_entries` ADD COLUMN `maximum` TEXT NOT NULL")
                }
            }
        }
        
        migrator.registerMigration("swap_orders_2") { db in
            try db.execute(sql: "DROP TABLE IF EXISTS `swap_orders`")
        }
        
        migrator.registerMigration("market_about") { db in
            let columns = try db.columns(in: "markets").map(\.name)
            if !columns.contains("descriptions") {
                try db.execute(sql: "ALTER TABLE `markets` ADD COLUMN `descriptions` TEXT")
            }
        }
        
        migrator.registerMigration("market_perps_action") { db in
            let columns = try db.columns(in: "markets").map(\.name)
            if !columns.contains("perps_market_id") {
                try db.execute(sql: "ALTER TABLE `markets` ADD COLUMN `perps_market_id` TEXT")
            }
        }
        
        migrator.registerMigration("market_categories") { db in
            try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS `market_categories` (
                `coin_id` TEXT NOT NULL,
                `category`  INTEGER NOT NULL,
                PRIMARY KEY(`coin_id`, `category`)
            )
            """)
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS index_market_categories_category ON market_categories(category)")
        }
        
        migrator.registerMigration("index_optimization_expired_messages") { db in
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS index_expired_messages_expire_at ON expired_messages(expire_at) WHERE expire_at IS NOT NULL")
        }
        
        migrator.registerMigration("index_optimization_safe_snapshots_2") { db in
            try db.execute(sql: "DROP INDEX IF EXISTS index_safe_snapshots_pending")
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS index_safe_snapshots_type_asset_id_created_at ON safe_snapshots(type, asset_id, created_at)")
        }
        
        migrator.registerMigration("message_caption") { db in
            let messageInfos = try db.columns(in: "messages")
            if !messageInfos.map(\.name).contains("caption") {
                try db.execute(sql: "ALTER TABLE messages ADD COLUMN caption TEXT")
            }
        }
        
        migrator.registerMigration("tokens_primitive_asset_id") { db in
            let columns = try db.columns(in: "tokens").map(\.name)
            if !columns.contains("primitive_asset_id") {
                try db.execute(sql: "ALTER TABLE tokens ADD COLUMN primitive_asset_id TEXT")
            }
        }
        
        migrator.registerMigration(
            "jobs_blaze_data_base64",
            merging: ["jobs_unencoded_plain_data"],
        ) { db, appliedIDs in
            let hasUnencodedPlainData = appliedIDs.contains("jobs_unencoded_plain_data")
            let plainCategories: Set<String> = ["PLAIN_TEXT", "PLAIN_POST", "PLAIN_LOCATION", "PLAIN_TRANSCRIPT"]
            let jobs = try Row.fetchCursor(
                db,
                sql: "SELECT rowid, blaze_message, action FROM jobs WHERE blaze_message IS NOT NULL",
            )
            while let row = try jobs.next() {
                let rowID: Int64 = row[0]
                let blob: Data = row[1]
                guard
                    var envelope = try? JSONSerialization.jsonObject(with: blob) as? [String: Any],
                    var params = envelope["params"] as? [String: Any]
                else {
                    continue
                }
                if let content = params.removeValue(forKey: "data") as? String {
                    let category = params["category"] as? String ?? ""
                    let action: String = row["action"]
                    let payload: Data?
                    if !hasUnencodedPlainData, action == "SEND_MESSAGE", plainCategories.contains(category) {
                        // Older transcripts can already contain the raw JSON array.
                        payload = Data(base64Encoded: content) ?? Data(content.utf8)
                    } else if category.hasPrefix("SIGNAL_") && category != "SIGNAL_KEY" {
                        payload = Data(content.utf8)
                    } else if ["_TEXT", "_POST", "_LOCATION", "_TRANSCRIPT"].contains(where: category.hasSuffix) {
                        payload = Data(content.utf8)
                    } else {
                        payload = Data(base64URLEncoded: content)
                    }
                    params["data_base64"] = payload?.base64RawURLEncodedString() ?? content
                }
                if var messages = params["messages"] as? [[String: Any]] {
                    for index in messages.indices {
                        if let content = messages[index].removeValue(forKey: "data") as? String {
                            messages[index]["data_base64"] = Data(base64URLEncoded: content)?.base64RawURLEncodedString() ?? content
                        }
                    }
                    params["messages"] = messages
                }
                envelope["params"] = params
                envelope.removeValue(forKey: "data")
                try db.execute(
                    sql: "UPDATE jobs SET blaze_message = ? WHERE rowid = ?",
                    arguments: [JSONSerialization.data(withJSONObject: envelope), rowID],
                )
            }
            
            let rows = try Row.fetchCursor(db, sql: "SELECT rowid, blaze_message_data FROM jobs WHERE blaze_message_data IS NOT NULL")
            while let row = try rows.next() {
                let rowID: Int64 = row[0]
                let blob: Data = row[1]
                guard
                    var message = try? JSONSerialization.jsonObject(with: blob) as? [String: Any],
                    let content = message.removeValue(forKey: "data") as? String
                else {
                    continue
                }
                message["data_base64"] = Data(base64URLEncoded: content)?.base64RawURLEncodedString() ?? content
                try db.execute(
                    sql: "UPDATE jobs SET blaze_message_data = ? WHERE rowid = ?",
                    arguments: [JSONSerialization.data(withJSONObject: message), rowID],
                )
            }
        }
        
        migrator.registerMigration("addresses_last_used_at") { db in
            let columns = try db.columns(in: "addresses").map(\.name)
            // A database rebuild can reset GRDB's migration history.
            guard !columns.contains("last_used_at") else {
                return
            }
            try db.execute(sql: "ALTER TABLE `addresses` ADD COLUMN `last_used_at` TEXT")
            let addressRows = try Row.fetchAll(
                db,
                sql: "SELECT address_id, chain_id, destination, COALESCE(tag, '') AS tag FROM addresses",
            )
            guard !addressRows.isEmpty else {
                return
            }
            
            struct AddressMatchKey: Hashable {
                let chainID: String
                let destination: String
                let tag: String
                
                init(chainID: String, destination: String, tag: String) {
                    self.chainID = chainID
                    self.destination = ChainID.evmChainIDs.contains(chainID) ? destination.lowercased() : destination
                    self.tag = tag
                }
            }
            
            let addresses = addressRows.map { row in
                (
                    addressID: row["address_id"] as String,
                    key: AddressMatchKey(
                        chainID: row["chain_id"],
                        destination: row["destination"],
                        tag: row["tag"],
                    ),
                )
            }
            let addressKeys = Set(addresses.map(\.key))
            
            // Local withdrawals store the full receiver (including tag) in the signed raw transaction.
            let sql = """
            SELECT t.chain_id, s.created_at, s.type, s.withdrawal, r.receiver_id
            FROM safe_snapshots s
                JOIN tokens t ON t.asset_id = s.asset_id
                LEFT JOIN raw_transactions r ON s.type = 'withdrawal'
                    AND r.request_id = s.trace_id AND r.type = ? AND r.state = ?
            WHERE s.withdrawal IS NOT NULL AND s.type IN ('snapshot', 'transaction', 'withdrawal')
            """
            let rows = try Row.fetchCursor(
                db,
                sql: sql,
                arguments: [RawTransaction.TransactionType.withdrawal.rawValue, RawTransaction.State.signed.rawValue],
            )
            var latest: [AddressMatchKey: Date] = [:]
            while let row = try rows.next() {
                let receiver: String?
                if row["type"] as String == "withdrawal" {
                    receiver = row["receiver_id"]
                } else {
                    let data: Data = row["withdrawal"]
                    receiver = try? JSONDecoder.default.decode(SafeSnapshot.Withdrawal.self, from: data).receiver
                }
                guard let receiver, !receiver.isEmpty else {
                    continue
                }
                let chainID: String = row["chain_id"]
                let matchedKey: AddressMatchKey?
                let exact = AddressMatchKey(chainID: chainID, destination: receiver, tag: "")
                if addressKeys.contains(exact) {
                    matchedKey = exact
                } else {
                    var found: AddressMatchKey?
                    for separator in receiver.indices where receiver[separator] == ":" {
                        let candidate = AddressMatchKey(
                            chainID: chainID,
                            destination: String(receiver[..<separator]),
                            tag: String(receiver[receiver.index(after: separator)...]),
                        )
                        if !candidate.tag.isEmpty && addressKeys.contains(candidate) {
                            found = candidate
                            break
                        }
                    }
                    matchedKey = found
                }
                guard let key = matchedKey else {
                    continue
                }
                let timestamp: String = row["created_at"]
                if let date = DateFormatter.iso8601Full.date(from: timestamp) ?? (try? Date(timestamp, strategy: .iso8601)) {
                    latest[key] = max(latest[key] ?? .distantPast, date)
                }
            }
            for address in addresses {
                if let date = latest[address.key] {
                    try db.execute(
                        sql: "UPDATE addresses SET last_used_at = ? WHERE address_id = ?",
                        arguments: [DateFormatter.iso8601Full.string(from: date), address.addressID],
                    )
                }
            }
        }
        
        return migrator
    }
    
}
