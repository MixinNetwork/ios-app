import Foundation
import GRDB

extension SignalKeyStore {
    
    public func storeSenderKey(_ record: Data, for name: SignalSenderKeyName) throws(StorageError) {
        try store.writeSync { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO sender_keys (groupId, senderId, record) VALUES (?, ?, ?)",
                arguments: [name.groupID, name.sender.storageIdentifier, record],
            )
        }
    }
    
    public func loadSenderKey(for name: SignalSenderKeyName) throws(StorageError) -> Data? {
        try store.readSync { db in
            try Data.fetchOne(
                db,
                sql: "SELECT record FROM sender_keys WHERE groupId = ? AND senderId = ?",
                arguments: [name.groupID, name.sender.storageIdentifier],
            )
        }
    }
    
    public func removeSenderKey(for name: SignalSenderKeyName) throws(StorageError) {
        try store.writeSync { db in
            try db.execute(
                sql: "DELETE FROM sender_keys WHERE groupId = ? AND senderId = ?",
                arguments: [name.groupID, name.sender.storageIdentifier],
            )
        }
    }
    
}
