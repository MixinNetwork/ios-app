import Foundation
import GRDB
import MixinFoundation

extension UserStore {
    
    public struct ConversationMatch: FetchableRecord, Decodable, Sendable {
        public let conversationID: String
        public let category: String
        public let name: String
        public let iconURL: String
        public let userID: String?
        public let isVerified: Bool
        public let identityNumber: String?
        public let membership: User.Membership?
        public let count: Int
    }
    
    public struct MessageMatch: FetchableRecord, Decodable, Sendable {
        public let messageID: String
        public let category: String
        public let content: String?
        public let caption: String?
        public let createdAt: String
        public let userID: String?
        public let fullName: String?
        public let avatarURL: String?
        public let isVerified: Bool
        public let identityNumber: String?
        public let membership: User.Membership?
    }
    
    /// Restarts indexing after messages were imported without being indexed.
    public func setNeedsFTSInitialization() async throws(StorageError) {
        try await write { [self] _ in
            userDefaults.database[.isFTSInitialized] = false
        }
    }
    
    // Continue from the last indexed message after an interrupted upgrade.
    public func indexMessageBatch(limit: Int) async throws(StorageError) -> Bool {
        try await write { [self] db in
            guard !userDefaults.database[.isFTSInitialized] else {
                return true
            }
            let cursor: Int64
            if let token = try String.fetchOne(db, sql: "SELECT id FROM messages_fts_v3 ORDER BY rowid DESC LIMIT 1") {
                guard let rowID = try Int64.fetchOne(db, sql: "SELECT rowid FROM messages WHERE id = ttou(?)", arguments: [token]) else {
                    try db.execute(sql: "DELETE FROM messages_fts_v3 WHERE id MATCH ?", arguments: [token])
                    return false
                }
                cursor = rowID
            } else {
                cursor = -1
            }
            try db.execute(
                sql: """
                INSERT INTO messages_fts_v3 (conversation_id, user_id, id, content, created_at)
                SELECT utot(m.conversation_id), utot(m.user_id), utot(m.id),
                    CASE WHEN m.category IN ('SIGNAL_TRANSCRIPT','PLAIN_TRANSCRIPT','ENCRYPTED_TRANSCRIPT') THEN (
                        SELECT GROUP_CONCAT(fts_content(message_id, category, content, media_name, caption), ' ')
                        FROM transcript_messages WHERE transcript_id = m.id
                    ) ELSE fts_content(m.id, m.category, m.content, m.name, m.caption) END,
                    i8tout(m.created_at)
                FROM messages m
                WHERE m.rowid > ? AND m.status != 'FAILED'
                    AND m.category IN (\(Messages.searchCategories),'SIGNAL_TRANSCRIPT','PLAIN_TRANSCRIPT','ENCRYPTED_TRANSCRIPT')
                ORDER BY m.rowid LIMIT ?
                """,
                arguments: [cursor, limit],
            )
            let finished = db.changesCount < limit
            if finished {
                db.afterNextTransaction { [self] _ in
                    userDefaults.database[.isFTSInitialized] = true
                }
            }
            return finished
        }
    }
    
}

extension UserStore.MessagesTable {
    
    fileprivate static var searchCategories: String {
        """
        'SIGNAL_TEXT','PLAIN_TEXT','ENCRYPTED_TEXT','SIGNAL_POST','PLAIN_POST','ENCRYPTED_POST',
        'SIGNAL_DATA','PLAIN_DATA','ENCRYPTED_DATA','SIGNAL_IMAGE','PLAIN_IMAGE','ENCRYPTED_IMAGE'
        """
    }
    
    private static var fallbackCondition: String {
        """
        m.category IN (\(searchCategories)) AND m.status != 'FAILED' AND
        CASE WHEN m.category IN ('SIGNAL_DATA','PLAIN_DATA','ENCRYPTED_DATA') THEN m.name
             WHEN m.category IN ('SIGNAL_IMAGE','PLAIN_IMAGE','ENCRYPTED_IMAGE') THEN m.caption
             ELSE m.content END LIKE :pattern ESCAPE '/'
        """
    }
    
    private static func prefixQuery(_ keyword: String) -> String {
        let escaped = keyword.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\"*"
    }
    
    public func searchConversations(
        keyword: String,
        limit: Int?,
    ) async throws(StorageError) -> [UserStore.ConversationMatch] where Executor == UserStore {
        try await database.read { db in
            let matches: String
            let pattern: String
            if database.userDefaults.database[.isFTSInitialized] {
                matches = """
                    SELECT ttou(conversation_id) AS cid, COUNT(*) AS count, MAX(rowid) AS latest
                    FROM messages_fts_v3 WHERE content MATCH :pattern
                    GROUP BY conversation_id ORDER BY latest DESC LIMIT :limit
                    """
                pattern = Self.prefixQuery(keyword)
            } else {
                matches = """
                    SELECT m.conversation_id AS cid, COUNT(*) AS count, c.last_message_created_at AS latest
                    FROM messages m LEFT JOIN conversations c ON c.conversation_id = m.conversation_id
                    WHERE \(Self.fallbackCondition)
                    GROUP BY m.conversation_id ORDER BY latest DESC LIMIT :limit
                    """
                pattern = "%\(keyword.sqlEscaped)%"
            }
            return try UserStore.ConversationMatch.fetchAll(
                db,
                sql: """
                SELECT r.cid AS conversationID, c.category,
                    IFNULL(CASE c.category WHEN 'CONTACT' THEN u.full_name ELSE c.name END, '') AS name,
                    IFNULL(CASE c.category WHEN 'CONTACT' THEN u.avatar_url ELSE c.icon_url END, '') AS iconURL,
                    u.user_id AS userID, IFNULL(u.is_verified, 0) AS isVerified,
                    u.identity_number AS identityNumber, u.membership, r.count
                FROM (\(matches)) r JOIN conversations c ON c.conversation_id = r.cid
                LEFT JOIN users u ON u.user_id = c.owner_id
                WHERE c.category IN ('CONTACT','GROUP') ORDER BY r.latest DESC
                """,
                arguments: ["pattern": pattern, "limit": limit ?? -1],
            )
        }
    }
    
    public func search(
        conversationID: String,
        keyword: String,
        before messageID: String?,
        limit: Int,
    ) async throws(StorageError) -> [UserStore.MessageMatch] where Executor == UserStore {
        try await database.read { db in
            let condition: String
            let arguments: StatementArguments
            if database.userDefaults.database[.isFTSInitialized] {
                let token = UserDatabaseFunctions.uuidTokenString(uuidString: conversationID)
                let query = "(content : \(Self.prefixQuery(keyword))) AND (conversation_id : \"\(token)\")"
                var cursor = Int64.max
                if let messageID {
                    cursor = try Int64.fetchOne(
                        db,
                        sql: "SELECT rowid FROM messages_fts_v3 WHERE id MATCH ? LIMIT 1",
                        arguments: [UserDatabaseFunctions.uuidTokenString(uuidString: messageID)],
                    ) ?? .max
                }
                condition = """
                    m.id IN (SELECT ttou(id) FROM messages_fts_v3
                             WHERE messages_fts_v3 MATCH ? AND rowid < ? ORDER BY rowid DESC LIMIT ?)
                    ORDER BY m.created_at DESC
                    """
                arguments = [query, cursor, limit]
            } else {
                condition = """
                    m.conversation_id = :cid AND \(Self.fallbackCondition)
                    AND m.rowid < IFNULL((SELECT rowid FROM messages WHERE id = :before), :max)
                    ORDER BY m.created_at DESC LIMIT :limit
                    """
                arguments = [
                    "cid": conversationID, "pattern": "%\(keyword.sqlEscaped)%",
                    "before": messageID, "max": Int64.max, "limit": limit,
                ]
            }
            return try UserStore.MessageMatch.fetchAll(
                db,
                sql: """
                SELECT m.id AS messageID, m.category, m.content, m.caption, m.created_at AS createdAt,
                    u.user_id AS userID, u.full_name AS fullName, u.avatar_url AS avatarURL,
                    IFNULL(u.is_verified, 0) AS isVerified, u.identity_number AS identityNumber, u.membership
                FROM messages m LEFT JOIN users u ON m.user_id = u.user_id WHERE \(condition)
                """,
                arguments: arguments,
            )
        }
    }
    
}
