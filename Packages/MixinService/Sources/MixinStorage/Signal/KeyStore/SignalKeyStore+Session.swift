import Foundation
import GRDB

extension SignalKeyStore {
    
    public func loadSession(for address: SignalAddress) throws(StorageError) -> Data? {
        try store.readSync { db in
            try Data.fetchOne(
                db,
                sql: "SELECT record FROM sessions WHERE address = ? AND device = ?",
                arguments: [address.name, address.deviceID],
            )
        }
    }
    
    public func subDeviceSessions(for name: String) throws(StorageError) -> [Int32] {
        try store.readSync { db in
            try Int32.fetchAll(
                db,
                sql: "SELECT device FROM sessions WHERE address = ? AND device != 1",
                arguments: [name],
            )
        }
    }
    
    public func allSessions(for name: String) throws(StorageError) -> [(deviceID: Int32, record: Data)] {
        try store.readSync { db in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT device, record FROM sessions WHERE address = ?",
                arguments: [name],
            )
            return rows.compactMap { row in
                guard let device: Int32 = row["device"],
                      let record: Data = row["record"]
                else {
                    return nil
                }
                return (deviceID: device, record: record)
            }
        }
    }
    
    public func sessionExists(userID: String) throws(StorageError) -> Bool {
        try store.readSync { db in
            try Int.fetchOne(
                db,
                sql: "SELECT 1 FROM sessions WHERE address = ? LIMIT 1",
                arguments: [userID],
            ) != nil
        }
    }
    
    public func storeSession(_ record: Data, for address: SignalAddress) throws(StorageError) {
        try store.writeSync { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO sessions (address, device, record, timestamp) VALUES (?, ?, ?, ?)",
                arguments: [address.name, address.deviceID, record, Date().timeIntervalSince1970],
            )
        }
    }
    
    public func sessionExists(address: SignalAddress) throws(StorageError) -> Bool {
        try store.readSync { db in
            try Int.fetchOne(
                db,
                sql: "SELECT 1 FROM sessions WHERE address = ? AND device = ? LIMIT 1",
                arguments: [address.name, address.deviceID],
            ) != nil
        }
    }
    
    @discardableResult
    public func deleteSession(for address: SignalAddress) throws(StorageError) -> Bool {
        try store.writeSync { db in
            try db.execute(
                sql: "DELETE FROM sessions WHERE address = ? AND device = ?",
                arguments: [address.name, address.deviceID],
            )
            return db.changesCount > 0
        }
    }
    
    @discardableResult
    public func deleteAllSessions(for name: String) throws(StorageError) -> Int {
        try store.writeSync { db in
            try db.execute(
                sql: "DELETE FROM sessions WHERE address = ?",
                arguments: [name],
            )
            return db.changesCount
        }
    }
    
}
