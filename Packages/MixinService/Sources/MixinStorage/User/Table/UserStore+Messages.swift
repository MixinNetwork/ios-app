import Foundation
import GRDB

extension UserStore {
    
    public typealias Messages = MessagesTable<UserStore>
    
    public struct DownloadedMediaEntry: Sendable, Equatable {
        
        public let messageID: String
        public let category: String
        public let mediaURL: String
        
        public init(
            messageID: String,
            category: String,
            mediaURL: String,
        ) {
            self.messageID = messageID
            self.category = category
            self.mediaURL = mediaURL
        }
        
    }
    
    public struct FailedMessageEntry: Sendable, Equatable {
        
        public let messageID: String
        public let createdAt: String
        
        public init(messageID: String, createdAt: String) {
            self.messageID = messageID
            self.createdAt = createdAt
        }
        
    }
    
    public struct MessagesTable<Executor: UserDatabaseExecutor>: Sendable {
        
        public typealias DownloadedMediaEntry = UserStore.DownloadedMediaEntry
        public typealias FailedMessageEntry = UserStore.FailedMessageEntry
        
        package let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func hasSentMessage(
            conversationID: String,
            userID: String,
        ) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.readChat { try $0.hasSentMessage(conversationID: conversationID, userID: userID) }
        }
        
        public func save(_ message: Message) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                var message = message
                try Self.mergePendingStatus(into: &message, in: db)
                try message.save(db)
            }
        }
        
        public func fetch(id messageID: String) async throws(Executor.DatabaseFailure) -> Message? {
            try await database.read { db in
                try Message.fetchOne(
                    db,
                    sql: "SELECT * FROM messages WHERE id = ? LIMIT 1",
                    arguments: [messageID],
                )
            }
        }
        
        public func fetch(ids messageIDs: [String]) async throws(Executor.DatabaseFailure) -> [Message] {
            guard !messageIDs.isEmpty else {
                return []
            }
            let placeholders = Array(repeating: "?", count: messageIDs.count).joined(separator: ", ")
            return try await database.read { db in
                try Message.fetchAll(
                    db,
                    sql: "SELECT * FROM messages WHERE id IN (\(placeholders))",
                    arguments: StatementArguments(messageIDs),
                )
            }
        }
        
        public func fetchQuoteMessageID(messageID: String) async throws(Executor.DatabaseFailure) -> String? {
            try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT quote_message_id FROM messages WHERE id = ? LIMIT 1",
                    arguments: [messageID],
                )
            }
        }
        
        public func fetchSync(id messageID: String) throws(StorageError) -> Message? where Executor == UserStore {
            try database.readSync { db in
                try Message.fetchOne(
                    db,
                    sql: "SELECT * FROM messages WHERE id = ? LIMIT 1",
                    arguments: [messageID],
                )
            }
        }
        
        public func fetch(
            conversationID: String,
            limit: Int,
        ) async throws(Executor.DatabaseFailure) -> [Message] {
            try await database.read { db in
                try Message.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM messages WHERE conversation_id = ?
                    ORDER BY created_at DESC, rowid DESC LIMIT ?
                    """,
                    arguments: [conversationID, limit],
                )
            }
        }
        
        public func messageExists(id messageID: String) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM messages WHERE id = ? LIMIT 1",
                    arguments: [messageID],
                ) != nil
            }
        }
        
        @discardableResult
        public func updateStatus(
            id messageID: String,
            status: String,
        ) async throws(Executor.DatabaseFailure) -> Bool {
            try await updateStatus(id: messageID, status: status, accountUserID: nil)
        }
        
        @discardableResult
        package func updateStatus(
            id messageID: String,
            status: String,
            accountUserID: String?,
        ) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.write { db in
                guard Self.statusOrder(status) > 0 else {
                    return false
                }
                let row = try Row.fetchOne(
                    db,
                    sql: "SELECT status, user_id, conversation_id FROM messages WHERE id = ?",
                    arguments: [messageID],
                )
                let currentStatus: String? = row?["status"]
                if currentStatus == nil || currentStatus == "FAILED" {
                    let pending = try Self.pendingStatus(for: messageID, in: db)
                    if Self.statusOrder(status) > Self.statusOrder(pending) {
                        try db.execute(
                            sql: """
                            INSERT OR REPLACE INTO properties (key, value, updated_at)
                            SELECT ?, ?, datetime('now')
                            WHERE NOT EXISTS (SELECT 1 FROM messages_history WHERE message_id = ?)
                            """,
                            arguments: [Self.receiptKey(messageID), status, messageID],
                        )
                    }
                    return false
                }
                // Start the countdown even if a receipt has already moved the status past SENT.
                if status == "SENT", currentStatus != "UNKNOWN" {
                    let now = Int64(Date().timeIntervalSince1970)
                    try db.execute(
                        sql: """
                        UPDATE expired_messages
                        SET expire_at = CAST(? + expire_in AS INTEGER)
                        WHERE message_id = ? AND expire_at IS NULL
                        """,
                        arguments: [now, messageID],
                    )
                }
                guard currentStatus != "UNKNOWN", Self.statusOrder(status) > Self.statusOrder(currentStatus) else {
                    return false
                }
                try db.execute(
                    sql: "UPDATE messages SET status = ? WHERE id = ?",
                    arguments: [status, messageID],
                )
                if status == "READ", currentStatus == "DELIVERED", let accountUserID,
                   let senderID: String = row?["user_id"], senderID != accountUserID,
                   let conversationID: String = row?["conversation_id"]
                {
                    try UserStore.refreshUnseenMessageCount(
                        conversationID: conversationID,
                        accountUserID: accountUserID,
                        in: db,
                    )
                }
                return true
            }
        }
        
        static func mergePendingStatus(into message: inout Message, in db: Database) throws {
            let key = receiptKey(message.messageID)
            guard let pending = try pendingStatus(for: message.messageID, in: db) else {
                // A newly arrived ciphertext must not revive an expired receipt.
                if message.status == "FAILED" {
                    try db.execute(sql: "DELETE FROM properties WHERE key = ?", arguments: [key])
                }
                return
            }
            if message.status == "FAILED" {
                return
            }
            if message.status != "UNKNOWN", statusOrder(pending) > statusOrder(message.status) {
                message.status = pending
            }
            try db.execute(
                sql: "DELETE FROM properties WHERE key = ?",
                arguments: [key],
            )
        }
        
        static var receiptKeyPrefix: String { "pending-message-status:" }
        
        static func receiptKey(_ messageID: String) -> String {
            receiptKeyPrefix + messageID
        }
        
        private static func pendingStatus(for messageID: String, in db: Database) throws -> String? {
            try String.fetchOne(
                db,
                sql: """
                SELECT value FROM properties WHERE key = ?
                  AND (updated_at > datetime('now', '-30 days')
                       OR EXISTS (SELECT 1 FROM messages WHERE id = ? AND status = 'FAILED'))
                """,
                arguments: [receiptKey(messageID), messageID],
            )
        }
        
        static func pruneExpiredPendingStatuses(in db: Database) throws {
            try db.execute(
                sql: """
                DELETE FROM properties
                WHERE key GLOB ? AND updated_at <= datetime('now', '-30 days')
                  AND NOT EXISTS (SELECT 1 FROM messages
                                  WHERE id = substr(properties.key, ?) AND status = 'FAILED')
                """,
                arguments: [receiptKeyPrefix + "*", receiptKeyPrefix.count + 1],
            )
        }
        
        static func statusOrder(_ status: String?) -> Int {
            switch status {
            case "SENDING":
                return 0
            case "SENT":
                return 1
            case "DELIVERED":
                return 2
            case "READ":
                return 3
            default:
                return -1
            }
        }
        
        public func updateContent(
            id messageID: String,
            content: String?,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE messages SET content = ? WHERE id = ?",
                    arguments: [content, messageID],
                )
            }
        }
        
        public func updateContentAndStatus(
            id messageID: String,
            content: String?,
            status: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE messages SET content = ?, status = ? WHERE id = ?",
                    arguments: [content, status, messageID],
                )
            }
        }
        
        public func updateCategory(
            id messageID: String,
            category: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE messages SET category = ? WHERE id = ?",
                    arguments: [category, messageID],
                )
            }
        }
        
        public func updateMediaStatus(
            id messageID: String,
            mediaStatus: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE messages SET media_status = ? WHERE id = ?",
                    arguments: [mediaStatus, messageID],
                )
            }
        }
        
        @discardableResult
        public func updateMediaStatusIfEligible(
            id messageID: String,
            mediaStatus: String,
        ) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.write { db in
                guard let row = try Row.fetchOne(
                    db,
                    sql: "SELECT category, media_status FROM messages WHERE id = ? LIMIT 1",
                    arguments: [messageID],
                ) else {
                    return false
                }
                let category: String = row["category"]
                let currentStatus: String? = row["media_status"]
                guard category != "MESSAGE_RECALL", currentStatus != mediaStatus else {
                    return false
                }
                if (mediaStatus == "PENDING" || mediaStatus == "CANCELED"),
                   currentStatus == "DONE" || currentStatus == "READ"
                {
                    return false
                }
                try db.execute(
                    sql: "UPDATE messages SET media_status = ? WHERE id = ? AND category != 'MESSAGE_RECALL'",
                    arguments: [mediaStatus, messageID],
                )
                return db.changesCount > 0
            }
        }
        
        @discardableResult
        public func updateMediaMessage(
            id messageID: String,
            mediaURL: String,
            mediaStatus: String,
            content: String?,
        ) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.write { db in
                if let content {
                    try db.execute(
                        sql: """
                        UPDATE messages
                        SET media_url = ?, media_status = ?, content = ?
                        WHERE id = ? AND category != 'MESSAGE_RECALL'
                        """,
                        arguments: [mediaURL, mediaStatus, content, messageID],
                    )
                } else {
                    try db.execute(
                        sql: """
                        UPDATE messages
                        SET media_url = ?, media_status = ?
                        WHERE id = ? AND category != 'MESSAGE_RECALL'
                        """,
                        arguments: [mediaURL, mediaStatus, messageID],
                    )
                }
                return db.changesCount > 0
            }
        }
        
        public func updateRemoteImageMetadata(
            id messageID: String,
            mediaURL: String,
            mediaSize: Int64,
            thumbImage: String?,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                if let thumbImage {
                    try db.execute(
                        sql: """
                        UPDATE messages
                        SET media_url = ?, media_size = ?, thumb_image = ?
                        WHERE id = ? AND category != 'MESSAGE_RECALL'
                        """,
                        arguments: [mediaURL, mediaSize, thumbImage, messageID],
                    )
                } else {
                    try db.execute(
                        sql: """
                        UPDATE messages
                        SET media_url = ?, media_size = ?
                        WHERE id = ? AND category != 'MESSAGE_RECALL'
                        """,
                        arguments: [mediaURL, mediaSize, messageID],
                    )
                }
            }
        }
        
        public func fetchDownloadedMedia(
            categories: [String],
            offset: Int,
            limit: Int,
        ) async throws(Executor.DatabaseFailure) -> [DownloadedMediaEntry] {
            guard !categories.isEmpty, limit > 0 else {
                return []
            }
            let placeholders = Array(repeating: "?", count: categories.count).joined(separator: ", ")
            return try await database.read { db in
                var arguments: [any DatabaseValueConvertible] = categories
                arguments.append(limit)
                arguments.append(offset)
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT id, category, media_url
                    FROM messages
                    WHERE category IN (\(placeholders))
                      AND media_status IN ('DONE', 'READ')
                      AND media_url IS NOT NULL
                      AND media_url != ''
                    ORDER BY rowid ASC
                    LIMIT ? OFFSET ?
                    """,
                    arguments: StatementArguments(arguments),
                )
                return rows.compactMap { row in
                    guard let id: String = row["id"],
                          let category: String = row["category"],
                          let mediaURL: String = row["media_url"]
                    else {
                        return nil
                    }
                    return DownloadedMediaEntry(
                        messageID: id,
                        category: category,
                        mediaURL: mediaURL,
                    )
                }
            }
        }
        
        public func fetchFailedMessagesPage(
            conversationID: String,
            userID: String,
            afterCreatedAt: String?,
            afterMessageID: String?,
            limit: Int,
        ) async throws(Executor.DatabaseFailure) -> [FailedMessageEntry] {
            guard limit > 0 else {
                return []
            }
            return try await database.read { db in
                let rows: [Row]
                if let afterCreatedAt, let afterMessageID {
                    rows = try Row.fetchAll(
                        db,
                        sql: """
                        SELECT id, created_at FROM messages
                        WHERE conversation_id = ? AND user_id = ? AND status = 'FAILED'
                          AND (created_at, id) > (?, ?)
                        ORDER BY created_at ASC, id ASC
                        LIMIT ?
                        """,
                        arguments: [
                            conversationID,
                            userID,
                            afterCreatedAt,
                            afterMessageID,
                            limit,
                        ],
                    )
                } else {
                    rows = try Row.fetchAll(
                        db,
                        sql: """
                        SELECT id, created_at FROM messages
                        WHERE conversation_id = ? AND user_id = ? AND status = 'FAILED'
                        ORDER BY created_at ASC, id ASC
                        LIMIT ?
                        """,
                        arguments: [conversationID, userID, limit],
                    )
                }
                return rows.compactMap { row in
                    guard let id: String = row["id"], let createdAt: String = row["created_at"] else {
                        return nil
                    }
                    return FailedMessageEntry(messageID: id, createdAt: createdAt)
                }
            }
        }
        
        public func fetchFailedMessageIDs(
            conversationID: String,
            userID: String,
            limit: Int,
        ) async throws(Executor.DatabaseFailure) -> [String] {
            try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: """
                    SELECT id FROM messages
                    WHERE conversation_id = ? AND user_id = ? AND status = 'FAILED'
                    ORDER BY created_at DESC
                    LIMIT ?
                    """,
                    arguments: [conversationID, userID, limit],
                )
            }
        }
        
        public func fetchFailedMessageIDsSync(
            conversationID: String,
            userID: String,
            limit: Int,
        ) throws(StorageError) -> [String] where Executor == UserStore {
            try database.readSync { db in
                try String.fetchAll(
                    db,
                    sql: """
                    SELECT id FROM messages
                    WHERE conversation_id = ? AND user_id = ? AND status = 'FAILED'
                    ORDER BY created_at DESC
                    LIMIT ?
                    """,
                    arguments: [conversationID, userID, limit],
                )
            }
        }
        
        public func markRecalled(id messageID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE messages
                    SET category = 'MESSAGE_RECALL',
                        content = NULL,
                        media_url = NULL,
                        media_mime_type = NULL,
                        media_size = NULL,
                        media_duration = NULL,
                        media_width = NULL,
                        media_height = NULL,
                        media_hash = NULL,
                        media_key = NULL,
                        media_digest = NULL,
                        media_status = NULL,
                        media_waveform = NULL,
                        thumb_image = NULL,
                        thumb_url = NULL,
                        name = NULL,
                        sticker_id = NULL,
                        shared_user_id = NULL,
                        quote_message_id = NULL,
                        quote_content = NULL,
                        caption = NULL
                    WHERE id = ?
                    """,
                    arguments: [messageID],
                )
            }
        }
        
        /// Messages without a queued duration, like attachments that have just been uploaded, take the
        /// current duration of the conversation, which may have changed since they were created.
        package func resolveOutgoingExpireIn(
            messageID: String,
            queuedDuration: Int64,
            conversationDuration: Int64,
        ) async throws(Executor.DatabaseFailure) -> Int64 {
            guard queuedDuration <= 0 else {
                return queuedDuration
            }
            guard conversationDuration > 0 else {
                return 0
            }
            return try await database.write { db in
                let savedDuration = try Int64.fetchOne(
                    db,
                    sql: "SELECT expire_in FROM expired_messages WHERE message_id = ?",
                    arguments: [messageID],
                )
                // Keep a countdown that has already started when the same message is sent again.
                guard savedDuration != conversationDuration else {
                    return conversationDuration
                }
                guard try Int.fetchOne(db, sql: "SELECT 1 FROM messages WHERE id = ?", arguments: [messageID]) != nil else {
                    return conversationDuration
                }
                try ExpiredMessage(
                    messageID: messageID,
                    expireIn: conversationDuration,
                    expireAt: nil,
                ).save(db)
                return conversationDuration
            }
        }
        
        public func fetchExpireAt(messageIDs: [String]) async throws(Executor.DatabaseFailure) -> [String: Int64] {
            guard !messageIDs.isEmpty else {
                return [:]
            }
            let placeholders = Array(repeating: "?", count: messageIDs.count).joined(separator: ", ")
            return try await database.read { db in
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT message_id, expire_at FROM expired_messages WHERE message_id IN (\(placeholders))",
                    arguments: StatementArguments(messageIDs),
                )
                var result: [String: Int64] = [:]
                for row in rows {
                    if let id: String = row["message_id"], let expireAt: Int64 = row["expire_at"] {
                        result[id] = expireAt
                    }
                }
                return result
            }
        }
        
        public func delete(id messageID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                if try Message.deleteOne(db, key: messageID) {
                    try db.execute(sql: "DELETE FROM properties WHERE key = ?", arguments: [Self.receiptKey(messageID)])
                }
            }
        }
        
    }
    
}

extension UserStore.Chat {
    
    static let messageSQL = """
        SELECT m.id, m.conversation_id, m.user_id, m.category, m.content, m.media_url, m.media_mime_type,
                m.media_size, m.media_duration, m.media_width, m.media_height, m.media_hash, m.media_key,
                m.media_digest, m.media_status, m.media_waveform, m.thumb_image, m.thumb_url, m.status, m.participant_id, m.snapshot_id, m.name,
                m.sticker_id, m.created_at,
            u.full_name as userFullName, u.identity_number as userIdentityNumber, u.avatar_url as userAvatarUrl,
            u.app_id as appId, u.membership as userMembership,
            u1.full_name as participantFullName, u1.user_id as participantUserId,
            COALESCE(a.icon_url, t.icon_url) AS token_icon, COALESCE(a.name, t.name) AS token_name, COALESCE(a.symbol, t.symbol) AS token_symbol,
            t.collection_hash AS token_collection_hash,
            COALESCE(s.amount, ss.amount) AS snapshot_amount, COALESCE(s.asset_id, ss.asset_id) AS snapshot_asset_id, COALESCE(s.type, ss.type) AS snapshot_type, COALESCE(s.memo, ss.memo) AS snapshot_memo,
            st.asset_width as assetWidth, st.asset_height as assetHeight, st.asset_url as assetUrl, st.asset_type as assetType, alb.category as assetCategory,
            m.action as actionName, m.shared_user_id as sharedUserId,
            su.full_name as sharedUserFullName, su.identity_number as sharedUserIdentityNumber,
            su.avatar_url as sharedUserAvatarUrl, su.app_id as sharedUserAppId,
            su.is_verified as sharedUserIsVerified, su.membership as sharedUserMembership,
            m.quote_message_id, m.quote_content, m.caption,
            mm.mentions, mm.has_read as hasMentionRead,
            CASE WHEN (SELECT 1 FROM pin_messages WHERE message_id = m.id) IS NULL THEN 0 ELSE 1 END AS pinned,
            alb.added as isStickerAdded, m.album_id, em.expire_in as expire_in
        FROM messages m
        LEFT JOIN users u ON m.user_id = u.user_id
        LEFT JOIN users u1 ON m.participant_id = u1.user_id
        LEFT JOIN snapshots s ON m.snapshot_id = s.snapshot_id
        LEFT JOIN safe_snapshots ss ON m.snapshot_id = ss.snapshot_id
        LEFT JOIN assets a ON s.asset_id = a.asset_id
        LEFT JOIN tokens t ON ss.asset_id = t.asset_id
        LEFT JOIN stickers st ON m.sticker_id = st.sticker_id
        LEFT JOIN albums alb ON alb.album_id = (
            SELECT album_id FROM sticker_relationships sr WHERE sr.sticker_id = m.sticker_id LIMIT 1
        )
        LEFT JOIN users su ON m.shared_user_id = su.user_id
        LEFT JOIN message_mentions mm ON m.id = mm.message_id
        LEFT JOIN expired_messages em ON m.id = em.message_id
    """
    
    public func message<T: FetchableRecord>(_ type: T.Type, id: String) throws -> T? {
        try T.fetchOne(db, sql: Self.messageSQL + " WHERE m.id = ?", arguments: [id])
    }
    
    public func messages<T: FetchableRecord>(
        _ type: T.Type,
        conversationID: String,
        anchorID: String?,
        older: Bool,
        limit: Int,
        categories: [String],
    ) throws -> [T] {
        var sql = Self.messageSQL + " WHERE m.conversation_id = ?"
        var arguments: StatementArguments = [conversationID]
        if let anchorID {
            let comparison = older ? "<" : ">"
            sql += " AND (m.created_at, m.rowid) \(comparison) (SELECT created_at, rowid FROM messages WHERE id = ?)"
            arguments += [anchorID]
        }
        if !categories.isEmpty {
            let placeholders = Array(repeating: "?", count: categories.count).joined(separator: ",")
            sql += " AND m.category IN (\(placeholders))"
            arguments += StatementArguments(categories)
        }
        let order = older ? "DESC" : "ASC"
        sql += " ORDER BY m.created_at \(order), m.rowid \(order) LIMIT ?"
        arguments += [limit]
        let rows = try T.fetchAll(db, sql: sql, arguments: arguments)
        return older ? rows.reversed() : rows
    }
    
    public func window<T: FetchableRecord>(
        _ type: T.Type,
        conversationID: String,
        around id: String,
        limit: Int,
    ) throws -> ([T], Bool, Bool)? {
        guard let center = try T.fetchOne(
            db,
            sql: Self.messageSQL + " WHERE m.id = ? AND m.conversation_id = ?",
            arguments: [id, conversationID],
        ) else {
            return nil
        }
        let before = min(10, limit)
        let above = try messages(
            type,
            conversationID: conversationID,
            anchorID: id,
            older: true,
            limit: before,
            categories: [],
        )
        let below = try messages(
            type,
            conversationID: conversationID,
            anchorID: id,
            older: false,
            limit: limit - before,
            categories: [],
        )
        return (above + [center] + below, above.count < before, below.count < limit - before)
    }
    
    package func gallery<T: FetchableRecord>(
        _ type: T.Type,
        conversationID: String,
        userID: String,
        anchorID: String?,
        count: Int,
    ) throws -> [T] {
        var sql = """
            SELECT * FROM messages WHERE conversation_id = ?
            AND category IN ('SIGNAL_IMAGE', 'PLAIN_IMAGE', 'ENCRYPTED_IMAGE',
                             'SIGNAL_VIDEO', 'PLAIN_VIDEO', 'ENCRYPTED_VIDEO',
                             'SIGNAL_LIVE', 'PLAIN_LIVE', 'ENCRYPTED_LIVE')
            AND status != 'FAILED' AND NOT (user_id = ? AND media_status != 'DONE')
            """
        var arguments: StatementArguments = [conversationID, userID]
        if let anchorID {
            let comparison = count < 0 ? "<" : ">"
            sql += " AND (created_at, rowid) \(comparison) (SELECT created_at, rowid FROM messages WHERE id = ?)"
            arguments += [anchorID]
        }
        sql += count < 0 || anchorID == nil
            ? " ORDER BY created_at DESC, rowid DESC LIMIT ?"
            : " ORDER BY created_at, rowid LIMIT ?"
        arguments += [abs(count)]
        let items = try T.fetchAll(db, sql: sql, arguments: arguments)
        return count < 0 ? Array(items.reversed()) : items
    }
    
    public func unread(conversationID: String, userID: String) throws -> (firstID: String?, count: Int) {
        let first = try Row.fetchOne(
            db,
            sql: """
            SELECT id, created_at FROM messages
            WHERE conversation_id = ? AND user_id != ? AND status = 'DELIVERED'
            AND created_at > COALESCE((
                SELECT MAX(created_at) FROM messages WHERE conversation_id = ? AND (
                    (user_id = ? AND status IN ('SENDING','DELIVERED','SENT','READ')) OR
                    (user_id != ? AND status = 'READ' AND category != 'SYSTEM_CONVERSATION')
                )
            ), '') ORDER BY created_at, rowid LIMIT 1
            """,
            arguments: [conversationID, userID, conversationID, userID, userID],
        )
        guard let first else {
            return (nil, 0)
        }
        let timestamp: String = first["created_at"]
        let count = try Int.fetchOne(
            db,
            sql: "SELECT COUNT(*) FROM messages WHERE conversation_id = ? AND created_at >= ?",
            arguments: [conversationID, timestamp],
        )
        return (first["id"], count ?? 0)
    }
    
    public func inviterID(conversationID: String, userID: String) throws -> String? {
        try String.fetchOne(
            db,
            sql: """
            SELECT user_id FROM messages WHERE conversation_id = ? AND category = 'SYSTEM_CONVERSATION'
            AND action = 'ADD' AND participant_id = ? ORDER BY created_at LIMIT 1
            """,
            arguments: [conversationID, userID],
        )
    }
    
    public func hasSentMessage(conversationID: String, userID: String) throws -> Bool {
        try Int.fetchOne(
            db,
            sql: """
            SELECT 1 FROM messages WHERE conversation_id = ? AND user_id = ?
            AND status IN ('SENDING', 'SENT', 'DELIVERED', 'READ') LIMIT 1
            """,
            arguments: [conversationID, userID],
        ) != nil
    }
    
}
