import Foundation
import GRDB

extension SignalStore {
    
    public typealias SenderKeys = SenderKeysTable<SignalStore>
    
    public struct SenderKeysTable<Executor: SignalDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func save(_ senderKey: SignalSenderKey) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try senderKey.save(db)
            }
        }
        
        public func fetch(
            groupID: String,
            senderID: String,
        ) async throws(Executor.DatabaseFailure) -> SignalSenderKey? {
            try await database.read { db in
                try SignalSenderKey
                    .filter(Column("groupId") == groupID && Column("senderId") == senderID)
                    .fetchOne(db)
            }
        }
        
        public func fetchAll() async throws(Executor.DatabaseFailure) -> [SignalSenderKey] {
            try await database.read { db in
                try SignalSenderKey.fetchAll(db)
            }
        }
        
        public func delete(groupID: String, senderID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                _ = try SignalSenderKey
                    .filter(Column("groupId") == groupID && Column("senderId") == senderID)
                    .deleteAll(db)
            }
        }
        
    }
    
}
