import Foundation
import GRDB

extension SignalStore {
    
    public typealias Sessions = SessionsTable<SignalStore>
    
    public struct SessionsTable<Executor: SignalDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func save(_ session: SignalSession) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try session.save(db)
            }
        }
        
        public func fetch(
            address: String,
            device: Int32,
        ) async throws(Executor.DatabaseFailure) -> SignalSession? {
            try await database.read { db in
                try SignalSession
                    .filter(Column("address") == address && Column("device") == device)
                    .fetchOne(db)
            }
        }
        
        public func fetch(address: String) async throws(Executor.DatabaseFailure) -> [SignalSession] {
            try await database.read { db in
                try SignalSession
                    .filter(Column("address") == address)
                    .fetchAll(db)
            }
        }
        
        public func fetchAll() async throws(Executor.DatabaseFailure) -> [SignalSession] {
            try await database.read { db in
                try SignalSession.fetchAll(db)
            }
        }
        
        public func delete(address: String, device: Int32) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                _ = try SignalSession
                    .filter(Column("address") == address && Column("device") == device)
                    .deleteAll(db)
            }
        }
        
        public func delete(address: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                _ = try SignalSession
                    .filter(Column("address") == address)
                    .deleteAll(db)
            }
        }
        
    }
    
}
