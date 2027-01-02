import Foundation
import GRDB

extension SignalStore {
    
    public typealias RatchetSenderKeys = RatchetSenderKeysTable<SignalStore>
    
    public struct RatchetSenderKeysTable<Executor: SignalDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func save(_ ratchet: SignalRatchetSenderKey) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try ratchet.save(db)
            }
        }
        
        public func fetch(
            groupID: String,
            senderID: String,
        ) async throws(Executor.DatabaseFailure) -> SignalRatchetSenderKey? {
            try await database.read { db in
                try SignalRatchetSenderKey.fetchOne(
                    db,
                    sql: "SELECT * FROM ratchet_sender_keys WHERE groupId = ? AND senderId = ? LIMIT 1",
                    arguments: [groupID, senderID],
                )
            }
        }
        
        public func fetchSync(
            groupID: String,
            senderID: String,
        ) throws(StorageError) -> SignalRatchetSenderKey? where Executor == SignalStore {
            try database.readSync { db in
                try SignalRatchetSenderKey.fetchOne(
                    db,
                    sql: "SELECT * FROM ratchet_sender_keys WHERE groupId = ? AND senderId = ? LIMIT 1",
                    arguments: [groupID, senderID],
                )
            }
        }
        
        public func delete(groupID: String, senderID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                _ = try SignalRatchetSenderKey
                    .filter(Column("groupId") == groupID && Column("senderId") == senderID)
                    .deleteAll(db)
            }
        }
        
    }
    
}
