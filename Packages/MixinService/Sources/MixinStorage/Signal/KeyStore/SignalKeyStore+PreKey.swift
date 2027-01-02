import Foundation
import GRDB

extension SignalKeyStore {
    
    public func loadPreKey(id: UInt32) throws(StorageError) -> Data? {
        try store.readSync { db in
            try Data.fetchOne(
                db,
                sql: "SELECT record FROM prekeys WHERE preKeyId = ?",
                arguments: [Int(id)],
            )
        }
    }
    
    public func storePreKey(_ record: Data, id: UInt32) throws(StorageError) {
        try store.writeSync { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO prekeys (preKeyId, record) VALUES (?, ?)",
                arguments: [Int(id), record],
            )
        }
    }
    
    public func preKeyExists(id: UInt32) throws(StorageError) -> Bool {
        try store.readSync { db in
            try Int.fetchOne(
                db,
                sql: "SELECT 1 FROM prekeys WHERE preKeyId = ? LIMIT 1",
                arguments: [Int(id)],
            ) != nil
        }
    }
    
    public func removePreKey(id: UInt32) throws(StorageError) {
        try store.writeSync { db in
            try db.execute(
                sql: "DELETE FROM prekeys WHERE preKeyId = ?",
                arguments: [Int(id)],
            )
        }
    }
    
}
