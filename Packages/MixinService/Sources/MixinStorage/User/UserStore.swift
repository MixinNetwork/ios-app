import Foundation
import GRDB
import MixinFoundation

public final class UserStore: Sendable {
    
    public let databaseURL: URL
    let userDefaults: AccountUserDefaults
    let identityNumber: String
    let groupIconsURL: URL
    package let lease: ExclusiveLease
    
    private let database: ManagedDatabase
    
    public var isClosed: Bool {
        database.isClosed
    }
    
    init(
        databaseURL: URL,
        groupIconsURL: URL,
        lease: ExclusiveLease,
        userDefaults: AccountUserDefaults,
        identityNumber: String,
        migrationPolicy: DatabaseMigrationPolicy,
        needsRebuild: Bool,
        onFatalError: (@Sendable (StorageError) -> Void)?,
    ) throws(StorageError) {
        guard lease.isActive else {
            throw .sessionClosed
        }
        let options = DatabaseOptions(
            label: "User",
            profile: lease.profile,
            foreignKeysEnabled: false,
            migrationPolicy: migrationPolicy,
        )
        let pool = try DatabaseOptions.openPool(
            at: databaseURL,
            options: options,
            migrator: Self.makeMigrator(isFTSInitialized: { userDefaults.database[.isFTSInitialized] }),
            lease: lease,
            prepareDatabase: Self.prepareDatabase,
            needsRebuild: needsRebuild,
        )
        self.groupIconsURL = groupIconsURL
        self.databaseURL = databaseURL
        self.userDefaults = userDefaults
        self.identityNumber = identityNumber
        self.lease = lease
        self.database = ManagedDatabase(
            databaseURL: databaseURL,
            pool: pool,
            lease: lease,
            isReadOnly: migrationPolicy == .readOnly,
            onFatalError: onFatalError,
        )
        if lease.profile == .mainApp && migrationPolicy != .readOnly {
            try writeSync { db in
                try Messages.pruneExpiredPendingStatuses(in: db)
                try Jobs.importPendingIncomingSyncs(in: db)
            }
        }
    }
    
    /// Opens only the user database, without write access. Requires shared storage access,
    /// so that it never overlaps with a migration, while another process owns the runtime.
    package static func openReadOnly(
        container: AppGroupContainer,
        identityNumber: String,
        lease: ExclusiveLease,
        userDefaults: AccountUserDefaults,
    ) throws(StorageError) -> UserStore {
        let version = userDefaults.user.read(.localVersion)
        let needsRebuild = userDefaults.user.read(.needsRebuildDatabase)
        guard version >= AppGroupUserDefaults.User.currentVersion, !needsRebuild else {
            throw .migrationRequiredInMainApp
        }
        return try UserStore(
            databaseURL: container.userDatabaseURL(identityNumber: identityNumber),
            groupIconsURL: container.groupIconsURL(identityNumber: identityNumber),
            lease: lease,
            userDefaults: userDefaults,
            identityNumber: identityNumber,
            migrationPolicy: .readOnly,
            needsRebuild: false,
            onFatalError: nil,
        )
    }
    
    static func prepareDatabase(_ db: Database) {
        db.add(tokenizer: MixinTokenizer.self)
        db.add(function: UserDatabaseFunctions.uuidToToken)
        db.add(function: UserDatabaseFunctions.tokenToUUID)
        db.add(function: UserDatabaseFunctions.iso8601ToUnixTime)
        db.add(function: UserDatabaseFunctions.ftsContent)
    }
    
    package func close() throws(StorageError) {
        try database.close()
    }
    
    public enum Maintenance: Sendable {
        case vacuum
        case analyze
        case backup(URL)
    }
    
    public func performMaintenance(_ operation: Maintenance) async throws(StorageError) {
        try await database.maintain { db in
            _ = try db.checkpoint(.full, on: nil)
            switch operation {
            case .vacuum:
                try db.execute(sql: "VACUUM")
            case .analyze:
                try db.execute(sql: "ANALYZE")
            case let .backup(destination):
                try db.execute(sql: "VACUUM INTO ?", arguments: [destination.path])
            }
        }
    }
    
    public func read<T: Sendable>(
        _ reader: @Sendable (Database) throws -> T,
    ) async throws(StorageError) -> T {
        try await database.read(reader)
    }
    
    public func readSync<T>(
        _ reader: (Database) throws -> T,
    ) throws(StorageError) -> T {
        try database.readSync(reader)
    }
    
    public func write<T: Sendable>(
        _ updates: @Sendable (Database) throws -> T,
    ) async throws(StorageError) -> T {
        try await database.write(updates)
    }
    
    public func writeSync<T>(
        _ updates: (Database) throws -> T,
    ) throws(StorageError) -> T {
        try database.writeSync(updates)
    }
    
}
