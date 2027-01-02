import Foundation
import GRDB

public struct DeviceTransferTablePage<Record: Sendable>: Sendable {
    public let records: [Record]
}

extension UserDatabaseExecutor {
    
    public func deviceTransferRowCount(table: String) async throws(DatabaseFailure) -> Int {
        try await read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)") ?? 0
        }
    }
    
    public func deviceTransferRecords<Record: FetchableRecord & Sendable>(
        table: String,
        idColumn: String,
        limit: Int,
        after lastID: String?,
    ) async throws(DatabaseFailure) -> [Record] {
        try await read { db in
            if let lastID {
                try Record.fetchAll(
                    db,
                    sql: """
                        SELECT * FROM \(table)
                        WHERE ROWID > IFNULL((SELECT ROWID FROM \(table) WHERE \(idColumn) = ?), 0)
                        ORDER BY ROWID LIMIT ?
                    """,
                    arguments: [lastID, limit],
                )
            } else {
                try Record.fetchAll(
                    db,
                    sql: "SELECT * FROM \(table) ORDER BY ROWID LIMIT ?",
                    arguments: [limit],
                )
            }
        }
    }
    
    public func deviceTransferRecords<Record: FetchableRecord & Sendable>(
        table: String,
        primaryIDColumn: String,
        secondaryIDColumn: String,
        limit: Int,
        after lastPrimaryID: String?,
        secondaryID lastSecondaryID: String?,
    ) async throws(DatabaseFailure) -> [Record] {
        try await read { db in
            if let lastPrimaryID, let lastSecondaryID {
                try Record.fetchAll(
                    db,
                    sql: """
                        SELECT * FROM \(table)
                        WHERE ROWID > IFNULL((SELECT ROWID FROM \(table) WHERE \(primaryIDColumn) = ? AND \(secondaryIDColumn) = ?), 0)
                        ORDER BY ROWID LIMIT ?
                    """,
                    arguments: [lastPrimaryID, lastSecondaryID, limit],
                )
            } else {
                try Record.fetchAll(
                    db,
                    sql: "SELECT * FROM \(table) ORDER BY ROWID LIMIT ?",
                    arguments: [limit],
                )
            }
        }
    }
    
    public func deviceTransferSave<Record: PersistableRecord & Sendable>(
        _ record: Record,
    ) async throws(DatabaseFailure) {
        try await write { db in
            try record.save(db)
        }
    }
    
    public func deviceTransferSaveConversation(
        _ conversation: Conversation,
    ) async throws(DatabaseFailure) {
        try await write { db in
            var conversation = conversation
            conversation.unseenMessageCount = try Int.fetchOne(
                db,
                sql: "SELECT unseen_message_count FROM conversations WHERE conversation_id = ?",
                arguments: [conversation.conversationID],
            ) ?? 0
            try conversation.save(db)
        }
    }
    
    public func deviceTransferMessageContent(
        conversationID: String,
        messageID: String,
    ) async throws(DatabaseFailure) -> String? {
        try await read { db in
            try String.fetchOne(
                db,
                sql: "SELECT content FROM messages WHERE conversation_id = ? AND id = ?",
                arguments: [conversationID, messageID],
            )
        }
    }
    
    /// A message may be included in several transcripts, each of them has its own copy of the file.
    public func deviceTransferAttachmentLocation(
        messageID: String,
    ) async throws(DatabaseFailure) -> (messageCategory: String?, messageMediaURL: String?, transcripts: [(id: String, mediaURL: String)]) {
        try await read { db in
            let messageRow = try Row.fetchOne(
                db,
                sql: "SELECT category, media_url FROM messages WHERE id = ?",
                arguments: [messageID],
            )
            let transcriptRows = try Row.fetchAll(
                db,
                sql: "SELECT transcript_id, media_url FROM transcript_messages WHERE message_id = ? AND media_url IS NOT NULL",
                arguments: [messageID],
            )
            return (
                messageCategory: messageRow?["category"],
                messageMediaURL: messageRow?["media_url"],
                transcripts: transcriptRows.map { row in
                    (id: row["transcript_id"], mediaURL: row["media_url"])
                },
            )
        }
    }
    
    public func deviceTransferUpdateLastMessages() async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(
                sql: """
                UPDATE conversations SET last_message_id = (
                    SELECT id FROM messages
                    WHERE conversation_id = conversations.conversation_id
                    ORDER BY created_at DESC LIMIT 1
                )
                """,
            )
            try db.execute(
                sql: """
                UPDATE conversations SET last_message_created_at = (
                    SELECT created_at FROM messages WHERE id = conversations.last_message_id
                )
                """,
            )
        }
    }
    
}

extension UserStore {
    
    /// Keeps the local message if it already exists.
    public func deviceTransferSaveMessage(_ message: Message) async throws(StorageError) {
        try await write { [self] db in
            guard try !message.exists(db) else {
                return
            }
            try message.insert(db)
            guard userDefaults.database[.isFTSInitialized] else {
                return
            }
            let children: [TranscriptMessage]
            if message.category.hasSuffix("_TRANSCRIPT") {
                children = try TranscriptMessage.fetchAll(
                    db,
                    sql: "SELECT * FROM transcript_messages WHERE transcript_id = ?",
                    arguments: [message.messageID],
                )
            } else {
                children = []
            }
            try Self.insertFTSContentIfNeeded(
                message: message,
                transcriptMessages: children,
                in: db,
            )
        }
    }
    
}
