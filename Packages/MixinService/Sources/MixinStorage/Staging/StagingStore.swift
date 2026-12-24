import Foundation
import GRDB
import MixinFoundation

public final class StagingStore: Sendable {
    
    public let databaseURL: URL
    
    package let database: ManagedDatabase
    
    public var isClosed: Bool {
        database.isClosed
    }
    
    convenience init(
        databaseURL: URL,
        lease: ExclusiveLease,
        migrationPolicy: DatabaseMigrationPolicy,
    ) throws(StorageError) {
        try self.init(
            databaseURL: databaseURL,
            lease: lease,
            migrationPolicy: migrationPolicy,
            needsRebuild: false,
            onFatalError: nil,
        )
    }
    
    init(
        databaseURL: URL,
        lease: ExclusiveLease,
        migrationPolicy: DatabaseMigrationPolicy,
        needsRebuild: Bool,
        onFatalError: (@Sendable (StorageError) -> Void)?,
    ) throws(StorageError) {
        guard lease.isActive else {
            throw .sessionClosed
        }
        let options = DatabaseOptions(
            label: "Task",
            profile: lease.profile,
            foreignKeysEnabled: false,
            migrationPolicy: migrationPolicy,
        )
        let pool = try DatabaseOptions.openPool(
            at: databaseURL,
            options: options,
            migrator: Self.makeMigrator(),
            lease: lease,
            prepareDatabase: nil,
            needsRebuild: needsRebuild,
        )
        self.databaseURL = databaseURL
        self.database = ManagedDatabase(
            databaseURL: databaseURL,
            pool: pool,
            lease: lease,
            isReadOnly: migrationPolicy == .readOnly,
            onFatalError: onFatalError,
        )
    }
    
    package func close() throws(StorageError) {
        try database.close()
    }
    
    public func save(_ message: StagedMessage) async throws(StorageError) {
        try await database.write { db in
            try db.execute(
                sql: """
                INSERT OR IGNORE INTO messages_blaze (_id, message, created_at)
                VALUES (?, ?, ?)
                """,
                arguments: [message.messageID, message.payload, message.createdAt],
            )
        }
    }
    
    public func fetch(messageID: String) async throws(StorageError) -> StagedMessage? {
        try await database.read { db in
            try StagedMessage.fetchOne(
                db,
                sql: "SELECT _id, message, created_at FROM messages_blaze WHERE _id = ?",
                arguments: [messageID],
            )
        }
    }
    
    public func fetchBatch(limit: Int) async throws(StorageError) -> [StagedMessage] {
        guard limit > 0 else {
            return []
        }
        return try await database.read { db in
            try StagedMessage.fetchAll(
                db,
                sql: """
                SELECT _id, message, created_at
                FROM messages_blaze
                ORDER BY created_at ASC
                LIMIT ?
                """,
                arguments: [limit],
            )
        }
    }
    
    public func fetchBatch(
        upToCreatedAt createdAt: String,
        limit: Int,
    ) async throws(StorageError) -> [StagedMessage] {
        guard limit > 0 else {
            return []
        }
        return try await database.read { db in
            try StagedMessage.fetchAll(
                db,
                sql: """
                SELECT _id, message, created_at
                FROM messages_blaze
                WHERE created_at <= ?
                ORDER BY created_at ASC
                LIMIT ?
                """,
                arguments: [createdAt, limit],
            )
        }
    }
    
    public func lastCreatedAt() async throws(StorageError) -> String? {
        try await database.read { db in
            try String.fetchOne(
                db,
                sql: """
                SELECT created_at FROM messages_blaze
                ORDER BY created_at DESC LIMIT 1
                """,
            )
        }
    }
    
    public func count() async throws(StorageError) -> Int {
        try await database.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM messages_blaze") ?? 0
        }
    }
    
    public func delete(messageID: String) async throws(StorageError) {
        try await database.write { db in
            try db.execute(
                sql: "DELETE FROM messages_blaze WHERE _id = ?",
                arguments: [messageID],
            )
        }
    }
    
    public func delete(messageIDs: [String]) async throws(StorageError) {
        guard !messageIDs.isEmpty else {
            return
        }
        let placeholders = Array(repeating: "?", count: messageIDs.count).joined(separator: ", ")
        try await database.write { db in
            try db.execute(
                sql: "DELETE FROM messages_blaze WHERE _id IN (\(placeholders))",
                arguments: StatementArguments(messageIDs),
            )
        }
    }
    
    static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("create_table") { db in
            try db.migrateLegacyTable(
                "messages_blaze",
                columns: [("_id", "TEXT PRIMARY KEY"), ("message", "BLOB NOT NULL"), ("created_at", "TEXT NOT NULL")],
                constraint: nil,
            )
            try db.execute(
                sql: "CREATE INDEX IF NOT EXISTS messages_blaze_index ON messages_blaze(created_at)",
            )
        }
        migrator.registerMigration("wcdb") { db in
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
    
}
