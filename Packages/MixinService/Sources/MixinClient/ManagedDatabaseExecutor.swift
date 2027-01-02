import GRDB
import MixinStorage

/// Only the descriptor survives between operations. The client resolves the pool
/// after any pending upgrade and holds its lease until the transaction finishes.
public struct ManagedDatabaseExecutor: DatabaseExecutor {
    
    public typealias DatabaseFailure = any Error
    
    private let client: MixinClient
    private let descriptor: ManagedDatabaseDescriptor
    
    public init(client: MixinClient, descriptor: ManagedDatabaseDescriptor) {
        self.client = client
        self.descriptor = descriptor
    }
    
    public func read<T: Sendable>(
        _ reader: @Sendable (Database) throws -> T,
    ) async throws -> T {
        try await client.managedDatabase(descriptor) { database in
            try await database.read(reader)
        }
    }
    
    public func write<T: Sendable>(
        _ updates: @Sendable (Database) throws -> T,
    ) async throws -> T {
        try await client.managedDatabase(descriptor) { database in
            try await database.write(updates)
        }
    }
    
}
