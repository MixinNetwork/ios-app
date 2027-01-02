import Darwin
import Foundation
import GRDB
import MixinFoundation
import SQLite3

public enum DatabaseMigrationPolicy: Sendable, Equatable {
    case migrate
    case requireUpToDate
    /// Like `requireUpToDate`, but SQLite rejects every write on the connection.
    case readOnly
}

extension ProcessProfile {
    
    public var maximumDatabaseReaderCount: Int {
        switch self {
        case .app:
            return DatabaseOptions.defaultMaximumReaderCount
        case .notificationServiceExtension, .shareExtension:
            return 2
        }
    }
    
    public var databaseBusyTimeout: TimeInterval {
        switch self {
        case .app:
            return 10
        case .shareExtension:
            return 5
        case .notificationServiceExtension:
            return 2
        }
    }
    
    public var databaseCacheSizeKiB: Int? {
        switch self {
        case .app:
            return nil
        case .notificationServiceExtension, .shareExtension:
            return 512
        }
    }
    
}

public struct DatabaseOptions: Sendable, Equatable {
    
    public static let defaultMaximumReaderCount = 5
    
    public let label: String
    public let busyTimeout: TimeInterval
    public let foreignKeysEnabled: Bool
    public let maximumReaderCount: Int
    public let cacheSizeKiB: Int?
    public let migrationPolicy: DatabaseMigrationPolicy
    
    public init(
        label: String,
        profile: ProcessProfile,
        foreignKeysEnabled: Bool,
        migrationPolicy: DatabaseMigrationPolicy,
    ) {
        self.label = label
        self.busyTimeout = profile.databaseBusyTimeout
        self.foreignKeysEnabled = foreignKeysEnabled
        self.maximumReaderCount = profile.maximumDatabaseReaderCount
        self.cacheSizeKiB = profile.databaseCacheSizeKiB
        self.migrationPolicy = migrationPolicy
    }
    
    /// Returns a per-database coordination URL that never touches the SQLite file inode
    /// (avoiding POSIX advisory lock loss) and avoids locking the entire parent directory.
    static func coordinationURL(for databaseURL: URL) -> URL {
        let parentURL = databaseURL
            .deletingLastPathComponent()
            .standardizedFileURL
            .resolvingSymlinksInPath()
        return parentURL.appendingPathComponent(
            databaseURL.lastPathComponent + ".coord",
            isDirectory: false,
        )
    }
    
    func makeGRDBConfiguration(
        lease: ExclusiveLease,
        prepareDatabase: (@Sendable (Database) throws -> Void)?,
    ) -> Configuration {
        let maxBusyRetries = max(1, Int((busyTimeout / 0.025).rounded()))
        let cacheSizeKiB = self.cacheSizeKiB
        var config = Configuration()
        config.label = label
        config.readonly = migrationPolicy == .readOnly
        config.busyMode = .callback { numberOfTries in
            guard lease.isActive, numberOfTries <= maxBusyRetries else {
                return false
            }
            usleep(25_000)
            return lease.isActive
        }
        config.foreignKeysEnabled = foreignKeysEnabled
        config.maximumReaderCount = maximumReaderCount
        config.observesSuspensionNotifications = true
        config.qos = .userInitiated
        config.prepareDatabase { db in
            // Follow GRDB DatabaseSharing guide: activate persistent WAL mode so
            // WAL/SHM companion files stay stable across process handoffs and concurrent access.
            if db.configuration.readonly == false {
                var flag: CInt = 1
                let code = withUnsafeMutablePointer(to: &flag) { flagPointer in
                    sqlite3_file_control(
                        db.sqliteConnection,
                        nil,
                        SQLITE_FCNTL_PERSIST_WAL,
                        flagPointer,
                    )
                }
                guard code == SQLITE_OK else {
                    throw DatabaseError(resultCode: ResultCode(rawValue: code))
                }
            }
            if let cacheSizeKiB {
                try db.execute(sql: "PRAGMA cache_size = -\(cacheSizeKiB)")
            }
            if let prepareDatabase {
                try prepareDatabase(db)
            }
        }
        return config
    }
    
    static func openPool(
        at url: URL,
        options: DatabaseOptions,
        migrator: DatabaseMigrator,
        lease: ExclusiveLease,
        prepareDatabase: (@Sendable (Database) throws -> Void)?,
        needsRebuild: Bool,
    ) throws(StorageError) -> DatabasePool {
        guard lease.isActive else {
            throw .sessionClosed
        }
        if options.migrationPolicy == .migrate {
            guard lease.profile == .app else {
                throw .migrationRequiredInMainApp
            }
            guard lease.storageMode == .exclusive else {
                throw .exclusiveStorageRequired
            }
        }
        let allowsMigration = options.migrationPolicy == .migrate && lease.profile == .app
        if !allowsMigration && !FileManager.default.fileExists(atPath: url.path) {
            throw .migrationRequiredInMainApp
        }
        if options.migrationPolicy != .readOnly {
            let parentURL = url.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(
                    at: parentURL,
                    withIntermediateDirectories: true,
                    attributes: nil,
                )
            } catch {
                let nsError = error as NSError
                if isPermissionError(nsError) {
                    throw .protectedDataUnavailable
                }
                throw .parentDirectoryCreationFailed(nsError.localizedDescription)
            }
        }
        
        let coordinationURL = Self.coordinationURL(for: url)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var openedPool: DatabasePool?
        var openError: StorageError?
        
        // Wrap pool opening and migration/schema checks inside a short-lived NSFileCoordinator
        // block targeting a per-database coordination URL (never the SQLite file itself).
        coordinator.coordinate(
            writingItemAt: coordinationURL,
            options: .forMerging,
            error: &coordinatorError,
        ) { _ in
            do {
                try lease.validate()
                let configuration = options.makeGRDBConfiguration(
                    lease: lease,
                    prepareDatabase: prepareDatabase,
                )
                let pool = try DatabasePool(path: url.path, configuration: configuration)
                do {
                    if allowsMigration {
                        if needsRebuild {
                            try lease.validate()
                            try pool.barrierWriteWithoutTransaction { db in
                                try db.execute(sql: "DROP TABLE IF EXISTS grdb_migrations")
                            }
                        }
                        try lease.validate()
                        try migrator.migrate(pool)
                    } else {
                        let completed = try pool.read { db in
                            try migrator.appliedMigrations(db)
                        }
                        guard completed == migrator.migrations else {
                            throw StorageError.migrationRequiredInMainApp
                        }
                    }
                    try lease.validate()
                    openedPool = pool
                } catch {
                    do {
                        try pool.close()
                    } catch {
                        throw StorageError.closeFailed(error.localizedDescription)
                    }
                    throw error
                }
            } catch is ExclusiveLease.RevokedError {
                openError = .sessionClosed
            } catch let error as DatabaseError {
                switch error.resultCode {
                case .SQLITE_PERM, .SQLITE_AUTH:
                    openError = .protectedDataUnavailable
                case .SQLITE_FULL:
                    openError = .diskFull
                case .SQLITE_INTERRUPT, .SQLITE_ABORT:
                    openError = .databaseSuspended
                default:
                    openError = .databaseOpenFailed(error.localizedDescription)
                }
            } catch let error as StorageError {
                openError = error
            } catch {
                if isPermissionError(error as NSError) {
                    openError = .protectedDataUnavailable
                } else {
                    openError = .databaseOpenFailed(error.localizedDescription)
                }
            }
        }
        
        if let openError {
            throw openError
        }
        if let coordinatorError {
            if isPermissionError(coordinatorError) {
                throw .protectedDataUnavailable
            }
            throw .fileCoordinationFailed(coordinatorError.localizedDescription)
        }
        guard let openedPool else {
            throw .databaseOpenFailed("NSFileCoordinator completed without returning a DatabasePool")
        }
        return openedPool
    }
    
    static func mapQueryError(
        _ error: any Error,
        lease: ExclusiveLease,
        isReadOnly: Bool,
        onFatalError: (@Sendable (StorageError) -> Void)?,
    ) -> StorageError {
        if let storageError = error as? StorageError {
            return storageError
        }
        if let dbError = error as? DatabaseError {
            switch dbError.resultCode {
            case .SQLITE_CORRUPT, .SQLITE_NOTADB:
                let mapped = StorageError.databaseCorrupted(code: dbError.extendedResultCode.rawValue)
                if lease.isActive, !isReadOnly {
                    onFatalError?(mapped)
                }
                return mapped
            case .SQLITE_ERROR:
                guard let message = dbError.message,
                      message.hasPrefix("no such table:"),
                      !message.hasPrefix("no such table: grdb_migrations")
                else {
                    return .queryFailed(dbError.localizedDescription)
                }
                let mapped = StorageError.tableLost(message)
                if lease.isActive, !isReadOnly {
                    onFatalError?(mapped)
                }
                return mapped
            case .SQLITE_FULL:
                let mapped = StorageError.diskFull
                if lease.isActive, !isReadOnly {
                    onFatalError?(mapped)
                }
                return mapped
            case .SQLITE_INTERRUPT, .SQLITE_ABORT:
                return .databaseSuspended
            case .SQLITE_PERM, .SQLITE_AUTH:
                return .protectedDataUnavailable
            default:
                return .queryFailed(dbError.localizedDescription)
            }
        }
        return .queryFailed(error.localizedDescription)
    }
    
    static func isPermissionError(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain {
            return error.code == NSFileReadNoPermissionError
                || error.code == NSFileWriteNoPermissionError
        }
        if error.domain == NSPOSIXErrorDomain {
            return error.code == Int(EPERM) || error.code == Int(EACCES)
        }
        return false
    }
    
}
