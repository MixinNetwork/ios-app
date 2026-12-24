import Foundation
import GRDB

extension SignalStore {
    
    static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        
        migrator.registerMigration("create_table") { db in
            try db.migrateLegacyTable(
                "identities",
                columns: [
                    ("address", "TEXT NOT NULL"),
                    ("registrationId", "INTEGER"),
                    ("publicKey", "BLOB NOT NULL"),
                    ("privateKey", "BLOB"),
                    ("nextPreKeyId", "INTEGER"),
                    ("timestamp", "REAL NOT NULL"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "prekeys",
                columns: [
                    ("preKeyId", "INTEGER NOT NULL"),
                    ("record", "BLOB NOT NULL"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "ratchet_sender_keys",
                columns: [
                    ("groupId", "TEXT NOT NULL"),
                    ("senderId", "TEXT NOT NULL"),
                    ("status", "TEXT NOT NULL"),
                ],
                constraint: "PRIMARY KEY(groupId, senderId)",
            )
            try db.migrateLegacyTable(
                "sender_keys",
                columns: [
                    ("groupId", "TEXT NOT NULL"),
                    ("senderId", "TEXT NOT NULL"),
                    ("record", "BLOB NOT NULL"),
                ],
                constraint: "PRIMARY KEY(groupId, senderId)",
            )
            try db.migrateLegacyTable(
                "sessions",
                columns: [
                    ("address", "TEXT NOT NULL"),
                    ("device", "INTEGER NOT NULL"),
                    ("record", "BLOB NOT NULL"),
                    ("timestamp", "REAL NOT NULL"),
                ],
                constraint: nil,
            )
            try db.migrateLegacyTable(
                "signed_prekeys",
                columns: [
                    ("preKeyId", "INTEGER NOT NULL"),
                    ("record", "BLOB NOT NULL"),
                    ("timestamp", "REAL NOT NULL"),
                ],
                constraint: nil,
            )
            let sqlStatements = [
                "CREATE UNIQUE INDEX IF NOT EXISTS identities_index_id ON identities(address)",
                "CREATE UNIQUE INDEX IF NOT EXISTS prekeys_index_id ON prekeys(preKeyId)",
                "CREATE UNIQUE INDEX IF NOT EXISTS sessions_multi_index ON sessions(address, device)",
                "CREATE UNIQUE INDEX IF NOT EXISTS signed_prekeys_index_id ON signed_prekeys(preKeyId)",
            ]
            for sql in sqlStatements {
                try db.execute(sql: sql)
            }
        }
        
        return migrator
    }
    
}
