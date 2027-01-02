import Foundation
import GRDB
import MixinClient

extension UserDatabaseExecutor {
    
    func playlistItems(
        conversationID: String,
        aboveMessageID: String,
        attachments: AttachmentStorageLocation,
    ) async throws -> [PlaylistItem] {
        try await read { db in
            guard let rowID = try Int64.fetchOne(
                db,
                sql: "SELECT rowid FROM messages WHERE id = ?",
                arguments: [aboveMessageID],
            ) else {
                return []
            }
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT id, media_url, name
                    FROM messages
                    WHERE conversation_id = ?
                        AND category IN ('SIGNAL_DATA', 'PLAIN_DATA', 'ENCRYPTED_DATA')
                        AND media_mime_type = 'audio/mpeg'
                        AND rowid < ?
                    ORDER BY created_at DESC
                """,
                arguments: [conversationID, rowID],
            )
            return rows.reversed().map { row in
                PlaylistItem(
                    messageID: row["id"],
                    mediaURL: row["media_url"],
                    name: row["name"],
                    attachments: attachments,
                )
            }
        }
    }
    
    func playlistItems(
        conversationID: String,
        belowMessageID: String,
        attachments: AttachmentStorageLocation,
    ) async throws -> [PlaylistItem] {
        try await read { db in
            guard let rowID = try Int64.fetchOne(
                db,
                sql: "SELECT rowid FROM messages WHERE id = ?",
                arguments: [belowMessageID],
            ) else {
                return []
            }
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT id, media_url, name
                    FROM messages
                    WHERE conversation_id = ?
                        AND category IN ('SIGNAL_DATA', 'PLAIN_DATA', 'ENCRYPTED_DATA')
                        AND media_mime_type = 'audio/mpeg'
                        AND rowid > ?
                    ORDER BY created_at ASC
                """,
                arguments: [conversationID, rowID],
            )
            return rows.map { row in
                PlaylistItem(
                    messageID: row["id"],
                    mediaURL: row["media_url"],
                    name: row["name"],
                    attachments: attachments,
                )
            }
        }
    }
    
}
