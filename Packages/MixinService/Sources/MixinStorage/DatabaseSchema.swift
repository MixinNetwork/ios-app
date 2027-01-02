import GRDB

// Tests compare the schema a store expects with a freshly migrated database.
// SQLite manages the internal tables of virtual tables.
public struct DatabaseSchema: Equatable, Sendable {
    
    public let tables: [String: String]
    public let indexes: Set<String>
    
    public init(
        tables: [String: String],
        indexes: Set<String>,
    ) {
        self.tables = tables
        self.indexes = indexes
    }
    
    public static func snapshot(in db: Database) throws -> DatabaseSchema {
        let sql = """
            SELECT name, type FROM sqlite_master
            WHERE sql IS NOT NULL AND name NOT GLOB 'sqlite_*' AND name NOT GLOB 'messages_fts_v3_*'
            """
        var tables: [String: String] = [:]
        var indexes: Set<String> = []
        for row in try Row.fetchAll(db, sql: sql) {
            let name: String = row["name"]
            let type: String = row["type"]
            switch type {
            case "table":
                tables[name] = try db.columns(in: name).map(\.name).joined(separator: " ")
            case "index":
                indexes.insert(name)
            default:
                throw StorageError.migrationFailed("Unsupported schema object: \(type) \(name)")
            }
        }
        return DatabaseSchema(tables: tables, indexes: indexes)
    }
    
}
