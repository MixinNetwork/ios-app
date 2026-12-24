import GRDB

extension Database {
    
    // WCDB added columns as models evolved. A pre-GRDB table may contain only a
    // subset of the columns that the create_table migration expects.
    func migrateLegacyTable(
        _ name: String,
        columns: [(String, String)],
        constraint: String?,
    ) throws {
        if try tableExists(name) {
            let existing = Set(try self.columns(in: name).map(\.name))
            for (column, definition) in columns where !existing.contains(column) {
                try execute(sql: "ALTER TABLE \(name) ADD COLUMN \(column) \(definition)")
            }
        } else {
            var definitions = columns.map { "\($0.0) \($0.1)" }
            if let constraint {
                definitions.append(constraint)
            }
            try execute(sql: "CREATE TABLE \(name)(\(definitions.joined(separator: ", ")))")
        }
    }
    
}
