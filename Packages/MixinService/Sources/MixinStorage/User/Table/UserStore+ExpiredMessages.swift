import Foundation
import GRDB

extension UserStore {
    
    public struct DeletedExpiredMessage: Sendable, Equatable {
        
        public let message: Message
        public let transcriptChildIDs: [String]
        
        public init(
            message: Message,
            transcriptChildIDs: [String],
        ) {
            self.message = message
            self.transcriptChildIDs = transcriptChildIDs
        }
        
    }
    
    public struct ExpiredMessageRemovalResult: Sendable, Equatable {
        
        public let deletedMessages: [DeletedExpiredMessage]
        public let nextExpireAt: Int64?
        public let hasMoreDue: Bool
        
        public init(
            deletedMessages: [DeletedExpiredMessage],
            nextExpireAt: Int64?,
            hasMoreDue: Bool,
        ) {
            self.deletedMessages = deletedMessages
            self.nextExpireAt = nextExpireAt
            self.hasMoreDue = hasMoreDue
        }
        
    }
    
    public typealias ExpiredMessages = ExpiredMessagesTable<UserStore>
    
    public struct ExpiredMessagesTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func fetch(messageID: String) async throws(Executor.DatabaseFailure) -> ExpiredMessage? {
            try await database.read { db in
                try ExpiredMessage.fetchOne(
                    db,
                    sql: "SELECT * FROM expired_messages WHERE message_id = ? LIMIT 1",
                    arguments: [messageID],
                )
            }
        }
        
        public func nextExpireAt() async throws(Executor.DatabaseFailure) -> Int64? {
            try await database.read { db in
                try Int64.fetchOne(
                    db,
                    sql: """
                    SELECT expire_at FROM expired_messages
                    WHERE expire_at IS NOT NULL
                    ORDER BY expire_at ASC
                    LIMIT 1
                    """,
                )
            }
        }
        
        public func save(_ expiredMessage: ExpiredMessage) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try expiredMessage.save(db)
            }
        }
        
        public func removeExpiredMessages(
            asOf now: Int64,
            accountUserID: String,
            limit: Int,
        ) async throws(Executor.DatabaseFailure) -> ExpiredMessageRemovalResult {
            guard limit > 0 else {
                let next = try await nextExpireAt()
                return ExpiredMessageRemovalResult(
                    deletedMessages: [],
                    nextExpireAt: next,
                    hasMoreDue: false,
                )
            }
            return try await database.write { db in
                let dueMessageIDs = try String.fetchAll(
                    db,
                    sql: """
                    SELECT message_id FROM expired_messages
                    WHERE expire_at IS NOT NULL AND expire_at <= ?
                    ORDER BY expire_at ASC
                    LIMIT ?
                    """,
                    arguments: [now, limit],
                )
                
                let deletedMessages = try Self.remove(ids: dueMessageIDs, accountUserID: accountUserID, in: db)
                let nextExpireAt = try Int64.fetchOne(
                    db,
                    sql: """
                    SELECT expire_at FROM expired_messages
                    WHERE expire_at IS NOT NULL
                    ORDER BY expire_at ASC
                    LIMIT 1
                    """,
                )
                return ExpiredMessageRemovalResult(
                    deletedMessages: deletedMessages,
                    nextExpireAt: nextExpireAt,
                    hasMoreDue: dueMessageIDs.count == limit,
                )
            }
        }
        
        /// Pass nil as `messageIDs` to delete every message in the conversation.
        package func delete(
            conversationID: String,
            messageIDs: [String]?,
            deleteConversation: Bool,
            accountUserID: String,
        ) async throws(Executor.DatabaseFailure) -> (messageIDs: [String], attachments: [DeletedExpiredMessage]) {
            try await database.write { db in
                if let messageIDs {
                    var deleted: [DeletedExpiredMessage] = []
                    // Keep each statement within the limits of SQLite variables and FTS5 expressions.
                    let batchSize = 500
                    for start in stride(from: 0, to: messageIDs.count, by: batchSize) {
                        let batch = messageIDs[start..<min(start + batchSize, messageIDs.count)]
                        let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ", ")
                        let ids = try String.fetchAll(
                            db,
                            sql: "SELECT id FROM messages WHERE conversation_id = ? AND id IN (\(placeholders))",
                            arguments: [conversationID] + StatementArguments(batch),
                        )
                        deleted += try Self.remove(ids: ids, accountUserID: accountUserID, in: db)
                    }
                    return (deleted.map(\.message.messageID), deleted)
                }
                
                let ids = try String.fetchAll(
                    db,
                    sql: "SELECT id FROM messages WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
                // Only these messages have transfers to cancel or files to remove.
                let attachments = try Message.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM messages WHERE conversation_id = ? AND category IN (
                        'SIGNAL_IMAGE', 'PLAIN_IMAGE', 'ENCRYPTED_IMAGE',
                        'SIGNAL_VIDEO', 'PLAIN_VIDEO', 'ENCRYPTED_VIDEO',
                        'SIGNAL_AUDIO', 'PLAIN_AUDIO', 'ENCRYPTED_AUDIO',
                        'SIGNAL_DATA', 'PLAIN_DATA', 'ENCRYPTED_DATA',
                        'SIGNAL_TRANSCRIPT', 'PLAIN_TRANSCRIPT', 'ENCRYPTED_TRANSCRIPT'
                    )
                    """,
                    arguments: [conversationID],
                )
                var childIDs: [String: [String]] = [:]
                for message in attachments where message.category.hasSuffix("_TRANSCRIPT") {
                    childIDs[message.messageID] = try String.fetchAll(
                        db,
                        sql: "SELECT message_id FROM transcript_messages WHERE transcript_id = ?",
                        arguments: [message.messageID],
                    )
                }
                
                let conversationMessages = "SELECT id FROM messages WHERE conversation_id = ?"
                for sql in [
                    "DELETE FROM transcript_messages WHERE transcript_id IN (\(conversationMessages))",
                    "DELETE FROM expired_messages WHERE message_id IN (\(conversationMessages))",
                    """
                    DELETE FROM properties WHERE key IN (
                        SELECT '\(Messages.receiptKeyPrefix)' || id FROM messages WHERE conversation_id = ?
                    )
                    """,
                    """
                    DELETE FROM jobs
                    WHERE action IN ('SEND_MESSAGE', 'UPLOAD_ATTACHMENT', 'UPLOAD_TRANSCRIPT_ATTACHMENT', 'RECOVER_ATTACHMENT')
                      AND message_id IN (\(conversationMessages))
                    """,
                    "DELETE FROM message_mentions WHERE conversation_id = ?",
                    "DELETE FROM pin_messages WHERE conversation_id = ?",
                    "DELETE FROM messages WHERE conversation_id = ?",
                ] {
                    try db.execute(sql: sql, arguments: [conversationID])
                }
                try db.execute(
                    sql: "DELETE FROM messages_fts_v3 WHERE conversation_id MATCH ?",
                    arguments: [UserDatabaseFunctions.uuidTokenString(uuidString: conversationID)],
                )
                if deleteConversation {
                    for table in ["participant_session", "participants", "conversations"] {
                        try db.execute(sql: "DELETE FROM \(table) WHERE conversation_id = ?", arguments: [conversationID])
                    }
                } else {
                    try db.execute(
                        sql: """
                        UPDATE conversations SET unseen_message_count = 0, last_message_id = NULL,
                            last_message_created_at = NULL, last_read_message_id = NULL
                        WHERE conversation_id = ?
                        """,
                        arguments: [conversationID],
                    )
                }
                let deletedAttachments = attachments.map { message in
                    DeletedExpiredMessage(
                        message: message,
                        transcriptChildIDs: childIDs[message.messageID] ?? [],
                    )
                }
                return (ids, deletedAttachments)
            }
        }
        
        private static func remove(
            ids: [String],
            accountUserID: String,
            in db: Database,
        ) throws -> [DeletedExpiredMessage] {
            guard !ids.isEmpty else {
                return []
            }
            let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ", ")
            let arguments = StatementArguments(ids)
            let messages = try Message.fetchAll(
                db,
                sql: "SELECT * FROM messages WHERE id IN (\(placeholders))",
                arguments: arguments,
            )
            var childIDs: [String: [String]] = [:]
            let children = try Row.fetchAll(
                db,
                sql: "SELECT transcript_id, message_id FROM transcript_messages WHERE transcript_id IN (\(placeholders))",
                arguments: arguments,
            )
            for child in children {
                let transcriptID: String = child["transcript_id"]
                childIDs[transcriptID, default: []].append(child["message_id"])
            }
            
            for sql in [
                "DELETE FROM messages WHERE id IN (\(placeholders))",
                "DELETE FROM message_mentions WHERE message_id IN (\(placeholders))",
                "DELETE FROM transcript_messages WHERE transcript_id IN (\(placeholders))",
                "DELETE FROM pin_messages WHERE message_id IN (\(placeholders))",
                "DELETE FROM expired_messages WHERE message_id IN (\(placeholders))",
                """
                DELETE FROM jobs
                WHERE action IN ('SEND_MESSAGE', 'UPLOAD_ATTACHMENT', 'UPLOAD_TRANSCRIPT_ATTACHMENT', 'RECOVER_ATTACHMENT')
                  AND message_id IN (\(placeholders))
                """,
            ] {
                try db.execute(sql: sql, arguments: arguments)
            }
            try db.execute(
                sql: "DELETE FROM properties WHERE key IN (\(placeholders))",
                arguments: StatementArguments(ids.map(Messages.receiptKey)),
            )
            let tokens = ids.map { id in
                "\"" + UserDatabaseFunctions.uuidTokenString(uuidString: id) + "\""
            }
            try db.execute(
                sql: "DELETE FROM messages_fts_v3 WHERE id MATCH ?",
                arguments: [tokens.joined(separator: " OR ")],
            )
            
            for (conversationID, messages) in Dictionary(grouping: messages, by: \.conversationID) {
                let placeholders = Array(repeating: "?", count: messages.count).joined(separator: ", ")
                let messageIDs = StatementArguments(messages.map(\.messageID))
                try db.execute(
                    sql: """
                    UPDATE messages
                    SET content = NULL
                    WHERE conversation_id = ? AND quote_message_id IN (\(placeholders)) AND category = 'MESSAGE_PIN'
                    """,
                    arguments: [conversationID] + messageIDs,
                )
                try db.execute(
                    sql: """
                    UPDATE conversations
                    SET last_message_id = (
                            SELECT id FROM messages
                            WHERE conversation_id = ?
                            ORDER BY created_at DESC, rowid DESC
                            LIMIT 1
                        ),
                        last_message_created_at = COALESCE(
                            (
                                SELECT created_at FROM messages
                                WHERE conversation_id = ?
                                ORDER BY created_at DESC, rowid DESC
                                LIMIT 1
                            ),
                            last_message_created_at
                        )
                    WHERE conversation_id = ? AND last_message_id IN (\(placeholders))
                    """,
                    arguments: [conversationID, conversationID, conversationID] + messageIDs,
                )
                if messages.contains(where: { $0.status != "READ" }) {
                    try UserStore.refreshUnseenMessageCount(
                        conversationID: conversationID,
                        accountUserID: accountUserID,
                        in: db,
                    )
                }
            }
            return messages.map { message in
                DeletedExpiredMessage(
                    message: message,
                    transcriptChildIDs: childIDs[message.messageID] ?? [],
                )
            }
        }
        
    }
    
}
