import Foundation
import GRDB
import Testing
@testable import MixinClient
@testable import MixinFoundation
@testable import MixinStorage

@Suite(.serialized)
struct ManagedDatabaseTests {
    
    private static let testSchema = DatabaseSchema(
        tables: [
            "grdb_migrations": "identifier",
            "items": "id name",
        ],
        indexes: [
            "index_items_name",
        ],
    )
    
    static let testDescriptor = ManagedDatabaseDescriptor(
        label: "TestManaged",
        fileName: "managed_test.db",
        foreignKeysEnabled: false,
        makeMigrator: makeMigrator,
        prepareDatabase: nil,
    )
    
    private static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("create_items") { db in
            try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS items (
                id TEXT NOT NULL PRIMARY KEY,
                name TEXT NOT NULL
            )
            """)
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS index_items_name ON items(name)")
        }
        return migrator
    }
    
    private static func makeTempDirectory() throws -> (URL, () -> Void) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mixin-managed-db-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (root, { try? FileManager.default.removeItem(at: root) })
    }
    
    @Test func signalAndStagingRejectOperationsAfterLeaseRevocation() async throws {
        let (root, cleanup) = try Self.makeTempDirectory()
        defer { cleanup() }
        let lease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
        let signal = try SignalStore(
            databaseURL: root.appendingPathComponent("signal.db"),
            lease: lease,
            migrationPolicy: .migrate,
        )
        defer { try? signal.close() }
        let staging = try StagingStore(
            databaseURL: root.appendingPathComponent("task.db"),
            lease: lease,
            migrationPolicy: .migrate,
        )
        defer { try? staging.close() }
        let keys = signal.preKeys
        let key = SignalPreKey(preKeyID: 42, record: Data([1]))
        let message = StagedMessage(messageID: "message", payload: Data([2]), createdAt: "1")
        try await keys.save([key])
        try await staging.save(message)
        #expect(try await keys.fetch(id: key.preKeyID) == key)
        #expect(try await staging.fetch(messageID: message.messageID) == message)
        
        lease.revoke()
        await #expect(throws: StorageError.sessionClosed) {
            try await keys.count()
        }
        await #expect(throws: StorageError.sessionClosed) {
            try await staging.delete(messageID: message.messageID)
        }
    }
    
    @Test func opensMigratesPersistsAndClosesAcrossLeaseCycles() async throws {
        let (root, cleanup) = try Self.makeTempDirectory()
        defer { cleanup() }
        
        let databaseURL = root.appendingPathComponent("managed_test.db", isDirectory: false)
        
        let lease1 = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
        let db1 = try ManagedDatabase(
            databaseURL: databaseURL,
            descriptor: Self.testDescriptor,
            lease: lease1,
            migrationPolicy: .migrate,
        )
        let snapshot = try await db1.read { db in
            try DatabaseSchema.snapshot(in: db)
        }
        #expect(snapshot == Self.testSchema)
        
        try await db1.write { db in
            try db.execute(
                sql: "INSERT INTO items (id, name) VALUES (?, ?)",
                arguments: ["1", "BTC-USD"],
            )
        }
        
        lease1.revoke()
        var threwSessionClosed = false
        do {
            _ = try await db1.read { db in
                try String.fetchOne(db, sql: "SELECT name FROM items WHERE id = '1'")
            }
        } catch StorageError.sessionClosed {
            threwSessionClosed = true
        }
        #expect(threwSessionClosed)
        try db1.close()
        #expect(db1.isClosed)
        
        let lease2 = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .shared)
        let db2 = try ManagedDatabase(
            databaseURL: databaseURL,
            descriptor: Self.testDescriptor,
            lease: lease2,
            migrationPolicy: .requireUpToDate,
        )
        let fetched = try await db2.read { db in
            try String.fetchOne(db, sql: "SELECT name FROM items WHERE id = '1'")
        }
        #expect(fetched == "BTC-USD")
        try db2.close()
    }
    
    @Test func registryClosesIncomingDatabaseAfterCloseAll() throws {
        let (root, cleanup) = try Self.makeTempDirectory()
        defer { cleanup() }
        
        let databaseURL = root.appendingPathComponent("managed_test.db", isDirectory: false)
        let lease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
        let registry = ManagedDatabaseRegistry()
        
        try registry.closeAll()
        
        let incoming = try ManagedDatabase(
            databaseURL: databaseURL,
            descriptor: Self.testDescriptor,
            lease: lease,
            migrationPolicy: .migrate,
        )
        var threwSessionClosed = false
        do {
            _ = try registry.store(incoming, for: Self.testDescriptor.fileName)
        } catch StorageError.sessionClosed {
            threwSessionClosed = true
        }
        #expect(threwSessionClosed)
        #expect(incoming.isClosed)
    }
    
    @Test func deleteFilesRemovesDatabaseAndCompanionFiles() async throws {
        let (root, cleanup) = try Self.makeTempDirectory()
        defer { cleanup() }
        
        let databaseURL = root.appendingPathComponent("managed_test.db", isDirectory: false)
        let lease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
        let db = try ManagedDatabase(
            databaseURL: databaseURL,
            descriptor: Self.testDescriptor,
            lease: lease,
            migrationPolicy: .migrate,
        )
        try await db.write { db in
            try db.execute(
                sql: "INSERT INTO items (id, name) VALUES (?, ?)",
                arguments: ["1", "ETH-USD"],
            )
        }
        try db.close()
        
        try ManagedDatabase.deleteFiles(at: databaseURL, lease: lease)
        #expect(!FileManager.default.fileExists(atPath: databaseURL.path))
        #expect(!FileManager.default.fileExists(atPath: databaseURL.path + "-wal"))
        #expect(!FileManager.default.fileExists(atPath: databaseURL.path + "-shm"))
        
        let reopened = try ManagedDatabase(
            databaseURL: databaseURL,
            descriptor: Self.testDescriptor,
            lease: lease,
            migrationPolicy: .migrate,
        )
        let count = try await reopened.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM items") ?? -1
        }
        #expect(count == 0)
        try reopened.close()
    }
    
    @Test func migrateAndDeleteRequireExclusiveStorageMode() throws {
        let (root, cleanup) = try Self.makeTempDirectory()
        defer { cleanup() }
        
        let databaseURL = root.appendingPathComponent("managed_test.db", isDirectory: false)
        let sharedLease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .shared)
        
        #expect(throws: StorageError.exclusiveStorageRequired) {
            _ = try ManagedDatabase(
                databaseURL: databaseURL,
                descriptor: Self.testDescriptor,
                lease: sharedLease,
                migrationPolicy: .migrate,
            )
        }
        #expect(throws: StorageError.exclusiveStorageRequired) {
            try ManagedDatabase.deleteFiles(at: databaseURL, lease: sharedLease)
        }
    }
    
    @Test func concurrentSharedPoolsReadAndWriteWithoutLeavingCoordFile() async throws {
        let (root, cleanup) = try Self.makeTempDirectory()
        defer { cleanup() }
        
        let databaseURL = root.appendingPathComponent("managed_test.db", isDirectory: false)
        let setupLease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .exclusive)
        let setupDB = try ManagedDatabase(
            databaseURL: databaseURL,
            descriptor: Self.testDescriptor,
            lease: setupLease,
            migrationPolicy: .migrate,
        )
        try setupDB.close()
        
        let mainLease = ExclusiveLease(id: UUID(), profile: .mainApp, storageMode: .shared)
        let shareLease = ExclusiveLease(id: UUID(), profile: .shareExtension, storageMode: .shared)
        let mainDB = try ManagedDatabase(
            databaseURL: databaseURL,
            descriptor: Self.testDescriptor,
            lease: mainLease,
            migrationPolicy: .requireUpToDate,
        )
        defer { try? mainDB.close() }
        let shareDB = try ManagedDatabase(
            databaseURL: databaseURL,
            descriptor: Self.testDescriptor,
            lease: shareLease,
            migrationPolicy: .requireUpToDate,
        )
        defer { try? shareDB.close() }
        
        let coordURL = DatabaseOptions.coordinationURL(for: databaseURL)
        #expect(!FileManager.default.fileExists(atPath: coordURL.path))
        
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for index in 0..<25 {
                    try await mainDB.write { db in
                        try db.execute(
                            sql: "INSERT INTO items (id, name) VALUES (?, ?)",
                            arguments: ["main-\(index)", "M\(index)"],
                        )
                    }
                }
            }
            group.addTask {
                for index in 0..<25 {
                    try await shareDB.write { db in
                        try db.execute(
                            sql: "INSERT INTO items (id, name) VALUES (?, ?)",
                            arguments: ["share-\(index)", "S\(index)"],
                        )
                    }
                }
            }
            try await group.waitForAll()
        }
        
        let mainCount = try await mainDB.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM items") ?? -1
        }
        let shareCount = try await shareDB.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM items") ?? -1
        }
        #expect(mainCount == 50)
        #expect(shareCount == 50)
        
        let shareCacheSize = try await shareDB.read { db in
            try Int.fetchOne(db, sql: "PRAGMA cache_size") ?? 0
        }
        #expect(shareCacheSize == -512)
    }
    
}
