import Foundation
import GRDB

extension UserStore {
    
    public typealias MessageMentions = MessageMentionsTable<UserStore>
    
    public struct MessageMentionsTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func fetch(messageID: String) async throws(Executor.DatabaseFailure) -> MessageMention? {
            try await database.read { db in
                try MessageMention.fetchOne(
                    db,
                    sql: "SELECT * FROM message_mentions WHERE message_id = ? LIMIT 1",
                    arguments: [messageID],
                )
            }
        }
        
        public func fetchUnreadMessageIDs(
            conversationID: String,
        ) async throws(Executor.DatabaseFailure) -> [String] {
            try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: """
                    SELECT mm.message_id
                    FROM message_mentions mm
                    LEFT JOIN messages m ON m.id = mm.message_id
                    WHERE mm.conversation_id = ? AND mm.has_read = 0
                    ORDER BY m.created_at ASC
                    """,
                    arguments: [conversationID],
                )
            }
        }
        
    }
    
}

extension UserStore.Chat {
    
    public func unreadMentions(conversationID: String) throws -> [String] {
        try String.fetchAll(
            db,
            sql: """
            SELECT mm.message_id FROM message_mentions mm LEFT JOIN messages m ON m.id = mm.message_id
            WHERE mm.conversation_id = ? AND mm.has_read = 0 ORDER BY m.created_at ASC
            """,
            arguments: [conversationID],
        )
    }
    
}
