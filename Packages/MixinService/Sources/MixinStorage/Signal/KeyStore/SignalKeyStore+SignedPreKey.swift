import Foundation
import GRDB

extension SignalKeyStore {
    
    public func loadSignedPreKey(id: UInt32) throws(StorageError) -> Data? {
        try store.readSync { db in
            try Data.fetchOne(
                db,
                sql: "SELECT record FROM signed_prekeys WHERE preKeyId = ?",
                arguments: [Int(id)],
            )
        }
    }
    
    public func storeSignedPreKey(_ record: Data, id: UInt32) throws(StorageError) {
        try store.writeSync { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO signed_prekeys (preKeyId, record, timestamp) VALUES (?, ?, ?)",
                arguments: [Int(id), record, Date().timeIntervalSince1970],
            )
        }
    }
    
    public func signedPreKeyExists(id: UInt32) throws(StorageError) -> Bool {
        try store.readSync { db in
            try Int.fetchOne(
                db,
                sql: "SELECT 1 FROM signed_prekeys WHERE preKeyId = ? LIMIT 1",
                arguments: [Int(id)],
            ) != nil
        }
    }
    
    public func removeSignedPreKey(id: UInt32) throws(StorageError) {
        try store.writeSync { db in
            try db.execute(
                sql: "DELETE FROM signed_prekeys WHERE preKeyId = ?",
                arguments: [Int(id)],
            )
        }
    }
    
}
