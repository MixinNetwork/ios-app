import GRDB

extension UserDatabaseExecutor {
    
    public func storageUsageConversations() async throws(DatabaseFailure) -> [ConversationStorageUsage] {
        try await read { db in
            try ConversationStorageUsage.fetchAll(db, sql: """
                SELECT c.conversation_id as conversationID, c.owner_id as ownerID, c.category, c.icon_url as iconURL, c.name,
                u.identity_number as ownerIdentityNumber, u.full_name as ownerFullName, u.avatar_url as ownerAvatarURL,
                u.is_verified as ownerIsVerified, u.app_id as ownerAppID, u.membership as ownerMembership,
                m.mediaSize
                FROM conversations c
                INNER JOIN (SELECT conversation_id, sum(media_size) as mediaSize FROM messages WHERE media_status = 'DONE' GROUP BY conversation_id) m
                    ON m.conversation_id = c.conversation_id
                INNER JOIN users u ON u.user_id = c.owner_id
                ORDER BY m.mediaSize DESC
                """)
        }
    }
    
    public func categoryStorageUsage(conversationID: String) async throws(DatabaseFailure) -> [ConversationCategoryStorage] {
        try await read { db in
            try ConversationCategoryStorage.fetchAll(
                db,
                sql: """
                SELECT category, SUM(media_size) AS mediaSize, COUNT(id) AS messageCount FROM messages
                WHERE conversation_id = ? AND media_status = 'DONE' GROUP BY category
                """,
                arguments: [conversationID],
            )
        }
    }
    
    public func mediaMessageIDs(
        conversationID: String,
        categories: [String],
    ) async throws(DatabaseFailure) -> [String] {
        try await read { db in
            try SQLRequest<String>(literal: """
                SELECT id FROM messages WHERE conversation_id = \(conversationID) AND category IN \(categories)
                """).fetchAll(db)
        }
    }
    
    public func mediaFilenames(categories: [String]) async throws(DatabaseFailure) -> [String] {
        try await read { db in
            try SQLRequest<String>(literal: """
                SELECT media_url FROM messages WHERE category IN \(categories) AND media_url IS NOT NULL
                """).fetchAll(db)
        }
    }
    
}
