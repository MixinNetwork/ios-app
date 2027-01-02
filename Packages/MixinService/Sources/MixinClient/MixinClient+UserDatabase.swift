import GRDB
import MixinStorage

extension MixinClient: UserDatabaseExecutor {
    
    public typealias DatabaseFailure = any Error
    
    // Resolve the active store on each access so retained handles survive suspension.
    public func read<T: Sendable>(
        _ reader: @Sendable (Database) throws -> T,
    ) async throws -> T {
        try await userStore { store in
            try await store.read(reader)
        }
    }
    
    public func write<T: Sendable>(
        _ updates: @Sendable (Database) throws -> T,
    ) async throws -> T {
        try await userStore { store in
            try await store.write(updates)
        }
    }
    
}
