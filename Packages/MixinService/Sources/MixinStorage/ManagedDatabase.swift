import Foundation
import GRDB
import MixinFoundation
import os

public struct ManagedDatabaseDescriptor: Sendable {
    
    public let label: String
    public let fileName: String
    public let foreignKeysEnabled: Bool
    public let makeMigrator: @Sendable () -> DatabaseMigrator
    public let prepareDatabase: (@Sendable (Database) throws -> Void)?
    
    public init(
        label: String,
        fileName: String,
        foreignKeysEnabled: Bool,
        makeMigrator: @escaping @Sendable () -> DatabaseMigrator,
        prepareDatabase: (@Sendable (Database) throws -> Void)?,
    ) {
        self.label = label
        self.fileName = fileName
        self.foreignKeysEnabled = foreignKeysEnabled
        self.makeMigrator = makeMigrator
        self.prepareDatabase = prepareDatabase
    }
    
}

public final class ManagedDatabase: Sendable {
    
    public let databaseURL: URL
    
    private let pool: DatabasePool
    private let lease: ExclusiveLease
    private let isReadOnly: Bool
    private let isClosedState: OSAllocatedUnfairLock<Bool>
    private let fatalErrorHandler: OSAllocatedUnfairLock<(@Sendable (StorageError) -> Void)?>
    
    public var isClosed: Bool {
        isClosedState.withLock { $0 }
    }
    
    package convenience init(
        databaseURL: URL,
        descriptor: ManagedDatabaseDescriptor,
        lease: ExclusiveLease,
        migrationPolicy: DatabaseMigrationPolicy,
    ) throws(StorageError) {
        try self.init(
            databaseURL: databaseURL,
            descriptor: descriptor,
            lease: lease,
            migrationPolicy: migrationPolicy,
            needsRebuild: false,
            onFatalError: nil,
        )
    }
    
    package convenience init(
        databaseURL: URL,
        descriptor: ManagedDatabaseDescriptor,
        lease: ExclusiveLease,
        migrationPolicy: DatabaseMigrationPolicy,
        needsRebuild: Bool,
        onFatalError: (@Sendable (StorageError) -> Void)?,
    ) throws(StorageError) {
        guard lease.isActive else {
            throw .sessionClosed
        }
        let options = DatabaseOptions(
            label: descriptor.label,
            profile: lease.profile,
            foreignKeysEnabled: descriptor.foreignKeysEnabled,
            migrationPolicy: migrationPolicy,
        )
        let pool = try DatabaseOptions.openPool(
            at: databaseURL,
            options: options,
            migrator: descriptor.makeMigrator(),
            lease: lease,
            prepareDatabase: descriptor.prepareDatabase,
            needsRebuild: needsRebuild,
        )
        self.init(
            databaseURL: databaseURL,
            pool: pool,
            lease: lease,
            isReadOnly: migrationPolicy == .readOnly,
            onFatalError: onFatalError,
        )
    }
    
    // Core stores supply their own tokenizer and migration policy.
    init(
        databaseURL: URL,
        pool: DatabasePool,
        lease: ExclusiveLease,
        isReadOnly: Bool,
        onFatalError: (@Sendable (StorageError) -> Void)?,
    ) {
        self.databaseURL = databaseURL
        self.pool = pool
        self.lease = lease
        self.isReadOnly = isReadOnly
        self.isClosedState = OSAllocatedUnfairLock(initialState: false)
        self.fatalErrorHandler = OSAllocatedUnfairLock(initialState: onFatalError)
    }
    
    package func setFatalErrorHandler(_ handler: (@Sendable (StorageError) -> Void)?) {
        fatalErrorHandler.withLock { $0 = handler }
    }
    
    func mapQueryError(_ error: any Error) -> StorageError {
        let handler = fatalErrorHandler.withLock { $0 }
        return DatabaseOptions.mapQueryError(
            error,
            lease: lease,
            isReadOnly: isReadOnly,
            onFatalError: handler,
        )
    }
    
    package static func deleteFiles(
        at databaseURL: URL,
        lease: ExclusiveLease,
    ) throws(StorageError) {
        guard lease.isActive else {
            throw .sessionClosed
        }
        guard lease.storageMode == .exclusive else {
            throw .exclusiveStorageRequired
        }
        guard FileManager.default.fileExists(atPath: databaseURL.deletingLastPathComponent().path) else {
            return
        }
        let coordinationURL = DatabaseOptions.coordinationURL(for: databaseURL)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var deleteError: StorageError?
        
        coordinator.coordinate(
            writingItemAt: coordinationURL,
            options: .forMerging,
            error: &coordinatorError,
        ) { _ in
            guard lease.isActive else {
                deleteError = .sessionClosed
                return
            }
            let files = FileManager.default
            let targets = [
                databaseURL,
                URL(fileURLWithPath: databaseURL.path + "-wal"),
                URL(fileURLWithPath: databaseURL.path + "-shm"),
                URL(fileURLWithPath: databaseURL.path + "-journal"),
            ]
            for target in targets {
                do {
                    try files.removeItem(at: target)
                } catch CocoaError.fileNoSuchFile {
                    continue
                } catch {
                    let nsError = error as NSError
                    if DatabaseOptions.isPermissionError(nsError) {
                        deleteError = .protectedDataUnavailable
                    } else {
                        deleteError = .queryFailed(nsError.localizedDescription)
                    }
                    return
                }
            }
        }
        
        if let deleteError {
            throw deleteError
        }
        if let coordinatorError {
            if DatabaseOptions.isPermissionError(coordinatorError) {
                throw .protectedDataUnavailable
            }
            throw .fileCoordinationFailed(coordinatorError.localizedDescription)
        }
    }
    
    package func close() throws(StorageError) {
        let shouldClose: Bool = isClosedState.withLock { closed in
            if closed {
                return false
            }
            closed = true
            return true
        }
        guard shouldClose else {
            return
        }
        do {
            try pool.close()
        } catch {
            throw .closeFailed(error.localizedDescription)
        }
    }
    
    public func read<T: Sendable>(
        _ reader: @Sendable (Database) throws -> T,
    ) async throws(StorageError) -> T {
        try ensureAvailable()
        do {
            return try await pool.read(reader)
        } catch {
            throw mapQueryError(error)
        }
    }
    
    public func readSync<T>(
        _ reader: (Database) throws -> T,
    ) throws(StorageError) -> T {
        try ensureAvailable()
        do {
            return try pool.read(reader)
        } catch {
            throw mapQueryError(error)
        }
    }
    
    public func write<T: Sendable>(
        _ updates: @Sendable (Database) throws -> T,
    ) async throws(StorageError) -> T {
        try ensureAvailable()
        do {
            return try await pool.write(updates)
        } catch {
            throw mapQueryError(error)
        }
    }
    
    func maintain(_ operation: @Sendable (Database) throws -> Void) async throws(StorageError) {
        try ensureAvailable()
        do {
            try await pool.writeWithoutTransaction { db in
                try self.ensureAvailable()
                try operation(db)
            }
        } catch {
            throw mapQueryError(error)
        }
    }
    
    public func writeSync<T>(
        _ updates: (Database) throws -> T,
    ) throws(StorageError) -> T {
        try ensureAvailable()
        do {
            return try pool.write(updates)
        } catch {
            throw mapQueryError(error)
        }
    }
    
    func ensureAvailable() throws(StorageError) {
        guard lease.isActive, !isClosedState.withLock({ $0 }) else {
            throw .sessionClosed
        }
    }
    
}
