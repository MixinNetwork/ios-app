import GRDB

public class TaskDatabase: Database {
    
    public private(set) static var current: TaskDatabase! = makeDatabaseWithDefaultLocation()
    
    public override class var config: Configuration {
        var config = super.config
        config.label = "Task"
        return config
    }
    
    public override var needsMigration: Bool {
        try! read { (db) -> Bool in
            let migrationsCompleted = try migrator.hasCompletedMigrations(db)
            return !migrationsCompleted
        }
    }
    
    private var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        
        migrator.registerMigration("create_table") { db in
            let messageBlaze = ColumnMigratableTableDefinition<MessageBlaze>(constraints: nil, columns: [
                .init(key: .messageId, constraints: "TEXT PRIMARY KEY"),
                .init(key: .message, constraints: "BLOB NOT NULL"),
                .init(key: .createdAt, constraints: "TEXT NOT NULL"),
            ])
            try self.migrateTable(with: messageBlaze, into: db)
            
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS messages_blaze_index ON messages_blaze(created_at)")
        }
        
        migrator.registerMigration("wcdb") { (db) in
            try db.execute(sql: "DROP INDEX IF EXISTS messages_blaze_conversation_indexs")
        }
        
        migrator.registerMigration("messages_blaze_data_base64") { db in
            let rows = try Row.fetchCursor(db, sql: "SELECT rowid, message FROM messages_blaze")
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
                    sql: "UPDATE messages_blaze SET message = ? WHERE rowid = ?",
                    arguments: [JSONSerialization.data(withJSONObject: message), rowID],
                )
            }
        }
        
        return migrator
    }
    
    public static func reloadCurrent() {
        current = makeDatabaseWithDefaultLocation()
        current.migrate()
    }
    
    private static func makeDatabaseWithDefaultLocation() -> TaskDatabase {
        let db = try! TaskDatabase(url: AppGroupContainer.taskDatabaseUrl)
        if AppGroupUserDefaults.User.needsRebuildDatabase {
            try? db.pool.barrierWriteWithoutTransaction { (db) -> Void in
                try db.execute(sql: "DROP TABLE IF EXISTS grdb_migrations")
            }
        }
        return db
    }
    
    public override func tableDidLose(with error: Error?, fileSize: Int64?, fileCreationDate: Date?) {
        let error: MixinServicesError = .databaseCorrupted(database: "task",
                                                           isAppExtension: isAppExtension,
                                                           error: error,
                                                           fileSize: fileSize,
                                                           fileCreationDate: fileCreationDate)
        reporter.report(error: error)
        Logger.database.error(category: "TaskDatabase", message: "Table lost with error: \(error)")
        AppGroupUserDefaults.User.needsRebuildDatabase = true
    }
    
    private func migrate() {
        try! migrator.migrate(pool)
    }
    
}
