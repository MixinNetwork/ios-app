import Foundation
import GRDB

extension SignalStore {
    
    public typealias SignedPreKeys = SignedPreKeysTable<SignalStore>
    
    public struct SignedPreKeysTable<Executor: SignalDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func save(_ signedPreKey: SignalSignedPreKey) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try signedPreKey.save(db)
            }
        }
        
        public func fetch(id preKeyID: Int) async throws(Executor.DatabaseFailure) -> SignalSignedPreKey? {
            try await database.read { db in
                try SignalSignedPreKey
                    .filter(Column("preKeyId") == preKeyID)
                    .fetchOne(db)
            }
        }
        
        public func fetchAll() async throws(Executor.DatabaseFailure) -> [SignalSignedPreKey] {
            try await database.read { db in
                try SignalSignedPreKey.fetchAll(db)
            }
        }
        
        public func maxPreKeyID() async throws(Executor.DatabaseFailure) -> Int? {
            try await database.read { db in
                try Int.fetchOne(db, sql: "SELECT MAX(preKeyId) FROM signed_prekeys")
            }
        }
        
        public func delete(id preKeyID: Int) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                _ = try SignalSignedPreKey
                    .filter(Column("preKeyId") == preKeyID)
                    .deleteAll(db)
            }
        }
        
    }
    
}
