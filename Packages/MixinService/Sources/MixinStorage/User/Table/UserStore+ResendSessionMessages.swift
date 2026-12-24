import Foundation
import GRDB

extension UserStore {
    
    public typealias ResendSessionMessages = ResendSessionMessagesTable<UserStore>
    
    public struct ResendSessionMessagesTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func save(_ record: ResendSessionMessage) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try record.save(db)
            }
        }
        
        public func fetch(
            messageID: String,
            userID: String,
            sessionID: String,
        ) async throws(Executor.DatabaseFailure) -> ResendSessionMessage? {
            try await database.read { db in
                try ResendSessionMessage
                    .filter(
                        Column("message_id") == messageID
                            && Column("user_id") == userID
                            && Column("session_id") == sessionID
                    )
                    .fetchOne(db)
            }
        }
        
    }
    
}
