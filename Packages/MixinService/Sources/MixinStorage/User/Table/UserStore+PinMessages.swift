import Foundation
import GRDB

extension UserStore {
    
    public typealias PinMessages = PinMessagesTable<UserStore>
    
    public struct PinMessagesTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func fetchMessageIDs(
            conversationID: String,
        ) async throws(Executor.DatabaseFailure) -> [String] {
            try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: """
                    SELECT message_id
                    FROM pin_messages
                    WHERE conversation_id = ?
                    ORDER BY created_at ASC
                    """,
                    arguments: [conversationID],
                )
            }
        }
        
        public func pinMessageExists(messageID: String) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM pin_messages WHERE message_id = ? LIMIT 1",
                    arguments: [messageID],
                ) != nil
            }
        }
        
    }
    
}

extension UserStore.Chat {
    
    public func pinned<T: FetchableRecord>(_ type: T.Type, conversationID: String) throws -> [T] {
        try T.fetchAll(
            db,
            sql: Self.messageSQL + " JOIN pin_messages p ON p.message_id = m.id WHERE p.conversation_id = ? ORDER BY m.created_at",
            arguments: [conversationID],
        )
    }
    
}
