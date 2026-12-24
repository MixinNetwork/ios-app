import Foundation
import GRDB
import MixinFoundation

extension UserStore {
    
    public typealias Conversations = ConversationsTable<UserStore>
    
    public struct ConversationsTable<Executor: UserDatabaseExecutor>: Sendable {
        
        package let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func fetchGroupProfile(
            conversationID: String,
            accountID: String,
        ) async throws(Executor.DatabaseFailure) -> (conversation: Conversation, memberCount: Int, isMember: Bool, isAdmin: Bool)? {
            try await database.read { db in
                guard let conversation = try Conversation.fetchOne(db, key: conversationID) else {
                    return nil
                }
                let count = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM participants WHERE conversation_id = ?",
                    arguments: [conversationID],
                ) ?? 0
                let role = try String.fetchOne(
                    db,
                    sql: "SELECT IFNULL(role, '') FROM participants WHERE conversation_id = ? AND user_id = ?",
                    arguments: [conversationID, accountID],
                )
                return (conversation, count, role != nil, role == "ADMIN" || role == "OWNER")
            }
        }
        
        public func fetchGroupsInCommon<T: FetchableRecord & Sendable>(
            _ type: T.Type,
            accountID: String,
            userID: String,
        ) async throws(Executor.DatabaseFailure) -> [T] {
            try await database.read { db in
                try T.fetchAll(
                    db,
                    sql: """
                    SELECT c.conversation_id, c.icon_url, IFNULL(c.name, '') AS name,
                           (SELECT COUNT(*) FROM participants WHERE conversation_id = c.conversation_id) AS participantsCount
                    FROM participants p JOIN conversations c ON c.conversation_id = p.conversation_id
                    WHERE p.user_id IN (?, ?) AND c.status = 1 AND c.category = 'GROUP'
                    GROUP BY c.conversation_id HAVING COUNT(*) = 2
                    ORDER BY c.last_message_created_at DESC
                    """,
                    arguments: [accountID, userID],
                )
            }
        }
        
        package func updateCodeURL(
            conversationID: String,
            codeURL: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE conversations SET code_url = ? WHERE conversation_id = ?",
                    arguments: [codeURL, conversationID],
                )
            }
        }
        
        public func updateGeneratedIcon(
            conversationID: String,
            previousIcon: String,
            filename: String,
        ) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE conversations SET icon_url = ?
                    WHERE conversation_id = ? AND category = 'GROUP' AND IFNULL(icon_url, '') = ?
                    """,
                    arguments: [filename, conversationID, previousIcon],
                )
                return db.changesCount > 0
            }
        }
        
        public func updatePinTime(
            _ pinTime: String?,
            conversationID: String,
            circleID: String?,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                if let circleID {
                    try db.execute(
                        sql: "UPDATE circle_conversations SET pin_time = ? WHERE conversation_id = ? AND circle_id = ?",
                        arguments: [pinTime, conversationID, circleID],
                    )
                } else {
                    try db.execute(
                        sql: "UPDATE conversations SET pin_time = ? WHERE conversation_id = ?",
                        arguments: [pinTime, conversationID],
                    )
                }
            }
        }
        
        public func exitGroup(conversationID: String, userID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE conversations SET unseen_message_count = 0, status = 2 WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
                try db.execute(sql: "DELETE FROM participant_session WHERE conversation_id = ?", arguments: [conversationID])
                try db.execute(
                    sql: "DELETE FROM participants WHERE conversation_id = ? AND user_id = ?",
                    arguments: [conversationID, userID],
                )
            }
        }
        
        public func updateMuteUntil(
            _ muteUntil: String,
            conversationID: String,
            contactID: String?,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                if let contactID {
                    try db.execute(
                        sql: "UPDATE users SET mute_until = ? WHERE user_id = ?",
                        arguments: [muteUntil, contactID],
                    )
                } else {
                    try db.execute(
                        sql: "UPDATE conversations SET mute_until = ? WHERE conversation_id = ?",
                        arguments: [muteUntil, conversationID],
                    )
                }
            }
        }
        
        public func save(_ conversation: Conversation) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try conversation.save(db)
            }
        }
        
        public func insertPlaceholderIfAbsent(
            conversationID: String,
            ownerID: String,
            createdAt: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    INSERT OR IGNORE INTO conversations (
                        conversation_id, owner_id, status, created_at
                    ) VALUES (?, ?, 0, ?)
                    """,
                    arguments: [conversationID, ownerID, createdAt],
                )
            }
        }
        
        package func setIncomingSyncPending(_ pending: Bool, conversationID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                let action = Jobs.IncomingSync.conversation
                let jobID = action.jobID(for: conversationID)
                if pending {
                    try db.execute(
                        sql: """
                        INSERT OR IGNORE INTO jobs (job_id, priority, action, conversation_id)
                        SELECT ?, 0, ?, conversation_id FROM conversations WHERE conversation_id = ? AND status != 1
                        """,
                        arguments: [jobID, action.rawValue, conversationID],
                    )
                } else {
                    try db.execute(sql: "DELETE FROM jobs WHERE job_id = ?", arguments: [jobID])
                }
            }
        }
        
        package func pendingIncomingSyncIDs() async throws(Executor.DatabaseFailure) -> [String] {
            try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: "SELECT conversation_id FROM jobs WHERE job_id GLOB ?",
                    arguments: [Jobs.IncomingSync.conversation.jobIDPrefix + "*"],
                )
            }
        }
        
        public func fetch(id conversationID: String) async throws(Executor.DatabaseFailure) -> Conversation? {
            try await database.read { db in
                try Conversation
                    .filter(Column("conversation_id") == conversationID)
                    .fetchOne(db)
            }
        }
        
        public func fetchAll() async throws(Executor.DatabaseFailure) -> [Conversation] {
            try await database.read { db in
                try Conversation.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM conversations
                    ORDER BY pin_time DESC, last_message_created_at DESC
                    """,
                )
            }
        }
        
        public func unreadMessageCount() async throws(Executor.DatabaseFailure) -> Int {
            try await database.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT IFNULL(SUM(unseen_message_count), 0) FROM conversations",
                ) ?? 0
            }
        }
        
        public func unreadMessageCountWithoutMuted() async throws(Executor.DatabaseFailure) -> Int {
            try await unreadMessageCountWithoutMuted(now: Date())
        }
        
        public func unreadMessageCountWithoutMuted(now: Date) async throws(Executor.DatabaseFailure) -> Int {
            let timestamp = DateFormatter.iso8601Full.string(from: now)
            return try await database.read { db in
                try Int.fetchOne(
                    db,
                    sql: """
                    SELECT IFNULL(SUM(unseen_message_count), 0)
                    FROM (
                        SELECT
                            c.unseen_message_count,
                            CASE WHEN c.category = 'CONTACT' THEN u.mute_until ELSE c.mute_until END AS muteUntil
                        FROM conversations c
                        INNER JOIN users u ON u.user_id = c.owner_id
                        WHERE IFNULL(muteUntil, '') < ?
                    )
                    """,
                    arguments: [timestamp],
                ) ?? 0
            }
        }
        
        public func updateStatus(
            id conversationID: String,
            status: Int,
            expireIn: Int64?,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE conversations SET status = ?, expire_in = ? WHERE conversation_id = ?",
                    arguments: [status, expireIn, conversationID],
                )
            }
        }
        
        package func discardUncreatableConversation(
            id conversationID: String,
            accountUserID: String,
        ) async throws(Executor.DatabaseFailure) -> [Message] {
            try await database.write { db in
                guard let conversation = try Conversation.fetchOne(db, key: conversationID),
                      conversation.status == 0,
                      try Int.fetchOne(
                          db,
                          sql: """
                          SELECT 1 FROM participants p LEFT JOIN users u USING (user_id)
                          WHERE p.conversation_id = ? AND p.user_id != ?
                              AND (u.identity_number > '0' OR u.user_id IS NULL)
                          LIMIT 1
                          """,
                          arguments: [conversationID, accountUserID],
                      ) == nil
                else {
                    return []
                }
                let attachments = try Message.fetchAll(
                    db,
                    sql: "SELECT * FROM messages WHERE conversation_id = ? AND (media_url IS NOT NULL OR category LIKE '%_TRANSCRIPT')",
                    arguments: [conversationID],
                )
                for sql in [
                    "DELETE FROM transcript_messages WHERE transcript_id IN (SELECT id FROM messages WHERE conversation_id = ?)",
                    "DELETE FROM expired_messages WHERE message_id IN (SELECT id FROM messages WHERE conversation_id = ?)",
                    "DELETE FROM message_mentions WHERE conversation_id = ?",
                    "DELETE FROM pin_messages WHERE conversation_id = ?",
                    "DELETE FROM messages WHERE conversation_id = ?",
                    "DELETE FROM participant_session WHERE conversation_id = ?",
                    "DELETE FROM participants WHERE conversation_id = ?",
                    "DELETE FROM conversations WHERE conversation_id = ?",
                    "DELETE FROM jobs WHERE conversation_id = ?",
                ] {
                    try db.execute(sql: sql, arguments: [conversationID])
                }
                try db.execute(
                    sql: "DELETE FROM messages_fts_v3 WHERE conversation_id MATCH ?",
                    arguments: [UserDatabaseFunctions.uuidTokenString(uuidString: conversationID)],
                )
                return attachments
            }
        }
        
        package func quitRejectedPlaceholder(
            conversationID: String,
            accountUserID: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE conversations SET status = 2, unseen_message_count = 0 WHERE conversation_id = ?
                        AND status = 0 AND IFNULL(category, '') = ''
                    """,
                    arguments: [conversationID],
                )
                guard db.changesCount > 0 else {
                    return
                }
                try db.execute(
                    sql: "DELETE FROM participant_session WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
                try db.execute(
                    sql: "DELETE FROM participants WHERE conversation_id = ? AND user_id = ?",
                    arguments: [conversationID, accountUserID],
                )
                try db.execute(
                    sql: "DELETE FROM jobs WHERE job_id = ?",
                    arguments: [Jobs.IncomingSync.conversation.jobID(for: conversationID)],
                )
            }
        }
        
        public func updateExpireIn(
            id conversationID: String,
            expireIn: Int64,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE conversations SET expire_in = ? WHERE conversation_id = ?",
                    arguments: [expireIn, conversationID],
                )
            }
        }
        
        public func delete(id conversationID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM jobs WHERE job_id = ?",
                    arguments: [Jobs.IncomingSync.conversation.jobID(for: conversationID)],
                )
                _ = try Conversation
                    .filter(Column("conversation_id") == conversationID)
                    .deleteAll(db)
            }
        }
        
    }
    
}

extension UserStore.Chat {
    
    private static func conversationSQL(inCircle: Bool) -> String {
        let pin = inCircle ? "cc.pin_time" : "c.pin_time"
        let membership = inCircle ? "JOIN circle_conversations cc ON cc.conversation_id = c.conversation_id AND cc.circle_id = ?" : ""
        return """
        SELECT c.conversation_id as conversationId, c.owner_id as ownerId, c.icon_url as iconUrl,
        c.announcement as announcement, c.category as category, c.name as name, c.status as status,
        c.last_read_message_id as lastReadMessageId, c.unseen_message_count as unseenMessageCount,
        (SELECT COUNT(*) FROM message_mentions mm WHERE mm.conversation_id = c.conversation_id AND mm.has_read = 0) as unseenMentionCount,
        CASE WHEN c.category = 'CONTACT' THEN u1.mute_until ELSE c.mute_until END as muteUntil,
        c.code_url as codeUrl, \(pin) as pinTime, c.expire_in as expireIn,
        m.content as content, m.category as contentType, em.expire_in as contentExpireIn, m.created_at as createdAt,
        m.user_id as senderId, u.full_name as senderFullName, u1.identity_number as ownerIdentityNumber,
        u1.full_name as ownerFullName, u1.avatar_url as ownerAvatarUrl, u1.is_verified as ownerIsVerified,
        u1.app_id as appId, u1.membership as ownerMembership,
        m.action as actionName, u2.full_name as participantFullName, u2.user_id as participantUserId, m.status as messageStatus, m.id as messageId,
        mm.mentions
        FROM conversations c
        LEFT JOIN messages m ON c.last_message_id = m.id
        LEFT JOIN users u ON u.user_id = m.user_id
        LEFT JOIN users u2 ON u2.user_id = m.participant_id
        LEFT JOIN message_mentions mm ON m.id = mm.message_id
        LEFT JOIN expired_messages em ON c.last_message_id = em.message_id
        INNER JOIN users u1 ON u1.user_id = c.owner_id
        \(membership)
        WHERE c.category IS NOT NULL
        """
    }
    
    package func conversationList<T: FetchableRecord>(
        _ type: T.Type,
        circleID: String?,
        limit: Int?,
    ) throws -> (items: [T], hasUnreadOutsideCircle: Bool) {
        var arguments: StatementArguments = []
        var hasUnread = false
        if let circleID {
            arguments += [circleID]
            hasUnread = try Bool.fetchOne(
                db,
                sql: """
                SELECT EXISTS(
                    SELECT 1 FROM conversations c WHERE unseen_message_count > 0 AND NOT EXISTS(
                        SELECT 1 FROM circle_conversations cc
                        WHERE cc.circle_id = ? AND cc.conversation_id = c.conversation_id
                    )
                )
                """,
                arguments: [circleID],
            ) ?? false
        }
        arguments += [limit ?? -1]
        let items = try T.fetchAll(
            db,
            sql: Self.conversationSQL(inCircle: circleID != nil) + " ORDER BY pinTime DESC, c.last_message_created_at DESC LIMIT ?",
            arguments: arguments,
        )
        return (items, hasUnread)
    }
    
    package func searchConversations<T: FetchableRecord>(
        _ type: T.Type,
        keyword: String,
        limit: Int?,
    ) throws -> [T] {
        try T.fetchAll(
            db,
            sql: """
            \(Self.conversationSQL(inCircle: false))
            AND ((c.category = 'GROUP' AND c.name LIKE :pattern ESCAPE '/')
                OR (c.category = 'CONTACT' AND u1.relationship = 'STRANGER' AND u1.full_name LIKE :pattern ESCAPE '/'))
            ORDER BY ((c.category = 'GROUP' AND c.name = :raw COLLATE NOCASE)
                OR (c.category = 'CONTACT' AND u1.full_name = :raw COLLATE NOCASE)) DESC,
                c.pin_time DESC, c.last_message_created_at DESC LIMIT :limit
            """,
            arguments: ["pattern": "%\(keyword.sqlEscaped)%", "raw": keyword, "limit": limit ?? -1],
        )
    }
    
    public func groupInviteLink(conversationID: String) throws -> String? {
        try String.fetchOne(
            db,
            sql: "SELECT code_url FROM conversations WHERE conversation_id = ?",
            arguments: [conversationID],
        )
    }
    
    public func conversation<T: FetchableRecord>(_ type: T.Type, id: String) throws -> T? {
        try T.fetchOne(db, sql: Self.conversationSQL(inCircle: false) + " AND c.conversation_id = ?", arguments: [id])
    }
    
    public func conversations<T: FetchableRecord>(_ type: T.Type) throws -> [T] {
        try T.fetchAll(db, sql: Self.conversationSQL(inCircle: false) + " ORDER BY c.pin_time DESC, c.last_message_created_at DESC")
    }
    
}
