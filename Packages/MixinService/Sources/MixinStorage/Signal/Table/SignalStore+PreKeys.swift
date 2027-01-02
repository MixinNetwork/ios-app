import Foundation
import GRDB

extension SignalStore {
    
    public typealias PreKeys = PreKeysTable<SignalStore>
    
    public struct PreKeysTable<Executor: SignalDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func save(_ preKeys: [SignalPreKey]) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                for preKey in preKeys {
                    try preKey.save(db)
                }
            }
        }
        
        public func fetch(id preKeyID: Int) async throws(Executor.DatabaseFailure) -> SignalPreKey? {
            try await database.read { db in
                try SignalPreKey
                    .filter(Column("preKeyId") == preKeyID)
                    .fetchOne(db)
            }
        }
        
        public func count() async throws(Executor.DatabaseFailure) -> Int {
            try await database.read { db in
                try SignalPreKey.fetchCount(db)
            }
        }
        
        public func maxPreKeyID() async throws(Executor.DatabaseFailure) -> Int? {
            try await database.read { db in
                try Int.fetchOne(db, sql: "SELECT MAX(preKeyId) FROM prekeys")
            }
        }
        
        public func delete(id preKeyID: Int) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                _ = try SignalPreKey
                    .filter(Column("preKeyId") == preKeyID)
                    .deleteAll(db)
            }
        }
        
    }
    
}
