import Foundation
import GRDB

extension UserStore {
    
    public typealias TranscriptMessages = TranscriptMessagesTable<UserStore>
    
    public struct TranscriptMessagesTable<Executor: UserDatabaseExecutor>: Sendable {
        
        package let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func fetch(transcriptID: String) async throws(Executor.DatabaseFailure) -> [TranscriptMessage] {
            try await database.read { db in
                try TranscriptMessage.fetchAll(
                    db,
                    sql: "SELECT * FROM transcript_messages WHERE transcript_id = ? ORDER BY created_at ASC",
                    arguments: [transcriptID],
                )
            }
        }
        
        public func fetch(
            transcriptID: String,
            messageID: String,
        ) async throws(Executor.DatabaseFailure) -> TranscriptMessage? {
            try await database.read { db in
                try TranscriptMessage.fetchOne(
                    db,
                    sql: """
                    SELECT * FROM transcript_messages
                    WHERE transcript_id = ? AND message_id = ?
                    LIMIT 1
                    """,
                    arguments: [transcriptID, messageID],
                )
            }
        }
        
        public func fetchChildMessageIDs(
            transcriptID: String,
        ) async throws(Executor.DatabaseFailure) -> [String] {
            try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: "SELECT message_id FROM transcript_messages WHERE transcript_id = ?",
                    arguments: [transcriptID],
                )
            }
        }
        
        @discardableResult
        public func updateMediaStatusIfEligible(
            transcriptID: String,
            messageID: String,
            mediaStatus: String,
        ) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.write { db in
                let currentStatus = try String.fetchOne(
                    db,
                    sql: """
                    SELECT media_status FROM transcript_messages
                    WHERE transcript_id = ? AND message_id = ?
                    LIMIT 1
                    """,
                    arguments: [transcriptID, messageID],
                )
                guard currentStatus != mediaStatus else {
                    return false
                }
                if (mediaStatus == "PENDING" || mediaStatus == "CANCELED"),
                   currentStatus == "DONE" || currentStatus == "READ"
                {
                    return false
                }
                try db.execute(
                    sql: """
                    UPDATE transcript_messages
                    SET media_status = ?
                    WHERE transcript_id = ? AND message_id = ?
                    """,
                    arguments: [mediaStatus, transcriptID, messageID],
                )
                return db.changesCount > 0
            }
        }
        
        public func updateDownloadedChild(
            transcriptID: String,
            messageID: String,
            mediaURL: String?,
            mediaStatus: String,
            mediaCategories: [String],
        ) async throws(Executor.DatabaseFailure) -> (updated: Bool, transcriptCompleted: Bool) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE transcript_messages
                    SET media_status = ?, media_url = ?
                    WHERE transcript_id = ? AND message_id = ?
                    """,
                    arguments: [mediaStatus, mediaURL, transcriptID, messageID],
                )
                let updated = db.changesCount > 0
                guard updated, mediaStatus == "DONE", !mediaCategories.isEmpty else {
                    return (updated, false)
                }
                let placeholders = Array(repeating: "?", count: mediaCategories.count)
                    .joined(separator: ", ")
                var arguments: [any DatabaseValueConvertible] = [transcriptID]
                arguments.append(contentsOf: mediaCategories)
                let hasUnfinished = try Int.fetchOne(
                    db,
                    sql: """
                    SELECT 1 FROM transcript_messages
                    WHERE transcript_id = ?
                      AND category IN (\(placeholders))
                      AND IFNULL(media_status, '') != 'DONE'
                    LIMIT 1
                    """,
                    arguments: StatementArguments(arguments),
                ) != nil
                guard !hasUnfinished else {
                    return (true, false)
                }
                try db.execute(
                    sql: """
                    UPDATE messages
                    SET media_status = 'DONE'
                    WHERE id = ? AND category != 'MESSAGE_RECALL' AND IFNULL(media_status, '') != 'DONE'
                    """,
                    arguments: [transcriptID],
                )
                return (true, db.changesCount > 0)
            }
        }
        
        public func saveUploadedChild(
            transcriptID: String,
            messageID: String,
            content: String,
            mediaKey: Data?,
            mediaDigest: Data?,
            mediaStatus: String,
            mediaCreatedAt: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE transcript_messages
                    SET content = ?,
                        media_key = ?,
                        media_digest = ?,
                        media_status = ?,
                        media_created_at = ?
                    WHERE transcript_id = ? AND message_id = ?
                    """,
                    arguments: [
                        content,
                        mediaKey,
                        mediaDigest,
                        mediaStatus,
                        mediaCreatedAt,
                        transcriptID,
                        messageID,
                    ],
                )
            }
        }
        
        public func clearMediaContent(
            transcriptID: String,
            messageID: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE transcript_messages
                    SET content = NULL
                    WHERE transcript_id = ? AND message_id = ?
                    """,
                    arguments: [transcriptID, messageID],
                )
            }
        }
        
    }
    
}

extension UserStore.Chat {
    
    package func transcript<T: FetchableRecord>(
        _ type: T.Type,
        id: String,
        messageID: String?,
    ) throws -> [T] {
        var sql = """
                SELECT m.message_id AS id, '' AS conversation_id, m.user_id, m.category, m.content, m.media_url,
                    m.media_mime_type, m.media_size, m.media_duration, m.media_width, m.media_height, NULL AS media_hash,
                    m.media_key, m.media_digest, m.media_status, m.media_waveform, m.thumb_image,
                    m.thumb_url, 'READ' AS status, NULL AS participant_id, NULL AS snapshot_id, m.media_name AS name,
                    m.sticker_id, m.created_at, IFNULL(u.full_name, m.user_full_name) as userFullName,
                    u.identity_number as userIdentityNumber, u.avatar_url as userAvatarUrl, u.app_id as appId,
                    u.membership as userMembership,
                    NULL AS participantFullName, NULL AS participantUserId,
                    NULL AS token_icon, NULL AS token_name, NULL AS token_symbol, NULL AS snapshot_amount,
                    NULL AS snapshot_asset_id, NULL AS snapshot_type, NULL AS snapshot_memo,
                    st.asset_width as assetWidth, st.asset_height as assetHeight, st.asset_url as assetUrl,
                    st.asset_type as assetType, alb.category as assetCategory, NULL AS actionName,
                    m.shared_user_id as sharedUserId, su.full_name as sharedUserFullName,
                    su.identity_number as sharedUserIdentityNumber, su.avatar_url as sharedUserAvatarUrl,
                    su.app_id as sharedUserAppId, su.is_verified as sharedUserIsVerified,
                    su.membership as sharedUserMembership,
                    m.quote_id AS quote_message_id,
                    m.quote_content, m.caption, m.mentions, 1 AS hasMentionRead, 0 AS pinned
                FROM transcript_messages m
                LEFT JOIN users u ON m.user_id = u.user_id
                LEFT JOIN stickers st ON m.sticker_id = st.sticker_id
                LEFT JOIN albums alb ON alb.album_id = (
                    SELECT album_id FROM sticker_relationships sr WHERE sr.sticker_id = m.sticker_id LIMIT 1
                )
                LEFT JOIN users su ON m.shared_user_id = su.user_id
                WHERE m.transcript_id = ?
            """
        var arguments: StatementArguments = [id]
        if let messageID {
            sql += " AND m.message_id = ?"
            arguments += [messageID]
        }
        return try T.fetchAll(db, sql: sql + " ORDER BY m.created_at, m.rowid", arguments: arguments)
    }
    
    public func children<T: FetchableRecord>(_ type: T.Type, id: String) throws -> [T] {
        try T.fetchAll(
            db,
            sql: "SELECT * FROM transcript_messages WHERE transcript_id = ? ORDER BY created_at, rowid",
            arguments: [id],
        )
    }
    
}
