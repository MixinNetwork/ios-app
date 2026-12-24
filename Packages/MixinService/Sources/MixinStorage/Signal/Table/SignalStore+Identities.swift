import Foundation
import GRDB

extension SignalStore {
    
    public typealias Identities = IdentitiesTable<SignalStore>
    
    public struct IdentitiesTable<Executor: SignalDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func save(_ identity: SignalIdentity) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try identity.save(db)
            }
        }
        
        public func fetch(address: String) async throws(Executor.DatabaseFailure) -> SignalIdentity? {
            try await database.read { db in
                try SignalIdentity
                    .filter(Column("address") == address)
                    .fetchOne(db)
            }
        }
        
        public func fetchAll() async throws(Executor.DatabaseFailure) -> [SignalIdentity] {
            try await database.read { db in
                try SignalIdentity.fetchAll(db)
            }
        }
        
        public func delete(address: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                _ = try SignalIdentity
                    .filter(Column("address") == address)
                    .deleteAll(db)
            }
        }
        
    }
    
}
