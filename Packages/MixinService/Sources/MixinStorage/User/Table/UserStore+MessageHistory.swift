import Foundation
import GRDB

extension UserStore {
    
    public typealias MessageHistoryTable = MessageHistoryRecords<UserStore>
    
    public struct MessageHistoryRecords<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func messageHistoryExists(messageID: String) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.read { db in
                try MessageHistory
                    .filter(Column("message_id") == messageID)
                    .fetchCount(db) > 0
            }
        }
        
        public func save(messageID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try MessageHistory(messageID: messageID).save(db)
            }
        }
        
    }
    
}
