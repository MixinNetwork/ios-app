import GRDB

/// Executes a synchronous transaction on the connection selected for this operation.
public protocol DatabaseExecutor<DatabaseFailure>: Sendable {
    
    associatedtype DatabaseFailure: Error
    
    func read<T: Sendable>(
        _ reader: @Sendable (Database) throws -> T,
    ) async throws(DatabaseFailure) -> T
    
    func write<T: Sendable>(
        _ updates: @Sendable (Database) throws -> T,
    ) async throws(DatabaseFailure) -> T
    
}

extension ManagedDatabase: DatabaseExecutor {
    
    public typealias DatabaseFailure = StorageError
    
}
