import Foundation
import GRDB
import MixinFoundation

public final class SignalStore: SignalDatabaseExecutor {
    
    public typealias DatabaseFailure = StorageError
    
    public let databaseURL: URL
    let lease: ExclusiveLease
    
    private let pool: DatabasePool
    private let database: ManagedDatabase
    
    public var isClosed: Bool {
        database.isClosed
    }
    
    package init(
        databaseURL: URL,
        lease: ExclusiveLease,
        migrationPolicy: DatabaseMigrationPolicy,
    ) throws(StorageError) {
        guard lease.isActive else {
            throw .sessionClosed
        }
        let options = DatabaseOptions(
            label: "Signal",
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
            needsRebuild: false,
        )
        self.databaseURL = databaseURL
        self.pool = pool
        self.lease = lease
        self.database = ManagedDatabase(
            databaseURL: databaseURL,
            pool: pool,
            lease: lease,
            isReadOnly: migrationPolicy == .readOnly,
            onFatalError: nil,
        )
    }
    
    package func setFatalErrorHandler(_ handler: (@Sendable (StorageError) -> Void)?) {
        database.setFatalErrorHandler(handler)
    }
    
    package func close() throws(StorageError) {
        try database.close()
    }
    
    public func read<T: Sendable>(
        _ reader: @Sendable (Database) throws -> T,
    ) async throws(StorageError) -> T {
        try await database.read(reader)
    }
    
    public func write<T: Sendable>(
        _ updates: @Sendable (Database) throws -> T,
    ) async throws(StorageError) -> T {
        try await database.write(updates)
    }
    
    public func readSync<T>(
        _ reader: (Database) throws -> T,
    ) throws(StorageError) -> T {
        try database.ensureAvailable()
        if let activeDB = currentTransactionDatabase() {
            do {
                return try reader(activeDB)
            } catch {
                throw database.mapQueryError(error)
            }
        }
        do {
            return try pool.read(reader)
        } catch {
            throw database.mapQueryError(error)
        }
    }
    
    public func writeSync<T>(
        _ updates: (Database) throws -> T,
    ) throws(StorageError) -> T {
        try database.ensureAvailable()
        if let activeDB = currentTransactionDatabase() {
            do {
                return try updates(activeDB)
            } catch {
                throw database.mapQueryError(error)
            }
        }
        do {
            return try pool.write(updates)
        } catch {
            throw database.mapQueryError(error)
        }
    }
    
    public func withTransactionSync<T>(
        _ body: () throws -> T,
    ) throws -> T {
        try database.ensureAvailable()
        if currentTransactionDatabase() != nil {
            return try body()
        }
        let key = transactionThreadKey
        do {
            return try pool.write { db in
                Thread.current.threadDictionary[key] = db
                defer {
                    Thread.current.threadDictionary.removeObject(forKey: key)
                }
                do {
                    return try body()
                } catch {
                    throw TransactionRollbackError(underlying: error)
                }
            }
        } catch let rollback as TransactionRollbackError {
            throw rollback.underlying
        } catch {
            throw database.mapQueryError(error)
        }
    }
    
    private var transactionThreadKey: String {
        "SignalStore.tx.\(ObjectIdentifier(self))"
    }
    
    private func currentTransactionDatabase() -> Database? {
        Thread.current.threadDictionary[transactionThreadKey] as? Database
    }
    
    package func pendingSenderKeyReceiptExists(
        messageID: String,
        groupID: String,
    ) async throws(StorageError) -> Bool {
        try await read { db in
            try SignalRatchetSenderKey.exists(db, key: [
                "groupId": groupID,
                "senderId": Self.receiptStorageIdentifier(messageID: messageID),
            ])
        }
    }
    
    /// Call synchronously from the Sender Key installation callback so the receipt and the key
    /// share the active SignalStore transaction. A rollback must discard both so the next
    /// attempt can decrypt the staged envelope again.
    package func recordPendingSenderKeyReceiptSync(groupID: String, messageID: String) throws(StorageError) {
        try writeSync { db in
            try SignalRatchetSenderKey(
                groupID: groupID,
                senderID: Self.receiptStorageIdentifier(messageID: messageID),
                status: "PENDING_RECEIPT",
            ).save(db)
        }
    }
    
    package func clearPendingSenderKeyReceipt(groupID: String, messageID: String) async throws(StorageError) {
        try await write { db in
            _ = try SignalRatchetSenderKey.deleteOne(db, key: [
                "groupId": groupID,
                "senderId": Self.receiptStorageIdentifier(messageID: messageID),
            ])
        }
    }
    
    // If the process exits after installing a Sender Key but before UserStore records the
    // message in history, the staged SIGNAL_KEY is replayed on restart. The receiver looks up
    // this ID to confirm that installation committed and resume without decrypting the envelope again.
    // The :receipt suffix keeps this row distinct from REQUESTING rows keyed by a numeric device ID suffix.
    private static func receiptStorageIdentifier(messageID: String) -> String {
        "\(messageID):receipt"
    }
    
}

private struct TransactionRollbackError: Error {
    let underlying: any Error
}
