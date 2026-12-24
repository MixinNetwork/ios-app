import Foundation
import MixinFoundation
import GRDB

extension UserStore {
    
    public struct SignalSendSnapshot: Sendable, Equatable {
        
        public let sessionIDs: [String]
        public let unsentSessions: [ParticipantSession]
        public let hasAnyOtherSignalSession: Bool
        
    }
    
    package struct EncryptedSendSnapshot: Sendable {
        
        package let remoteSession: ParticipantSession?
        package let extensionSessionID: String?
        package let extensionSession: ParticipantSession?
        package let sessionIDs: [String]
        
    }
    
    public typealias ParticipantSessions = ParticipantSessionsTable<UserStore>
    
    public struct ParticipantSessionsTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func save(_ session: ParticipantSession) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try session.save(db)
            }
        }
        
        public func saveBatch(_ sessions: [ParticipantSession]) async throws(Executor.DatabaseFailure) {
            guard !sessions.isEmpty else {
                return
            }
            try await database.write { db in
                for session in sessions {
                    try session.save(db)
                }
            }
        }
        
        public func fetch(conversationID: String) async throws(Executor.DatabaseFailure) -> [ParticipantSession] {
            try await database.read { db in
                try ParticipantSession.fetchAll(
                    db,
                    sql: "SELECT * FROM participant_session WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
            }
        }
        
        public func fetch(
            conversationID: String,
            userID: String,
            sessionID: String,
        ) async throws(Executor.DatabaseFailure) -> ParticipantSession? {
            try await database.read { db in
                try ParticipantSession.fetchOne(
                    db,
                    sql: """
                    SELECT * FROM participant_session
                    WHERE conversation_id = ? AND user_id = ? AND session_id = ?
                    LIMIT 1
                    """,
                    arguments: [conversationID, userID, sessionID],
                )
            }
        }
        
        package func fetchEncryptedSendSnapshot(
            conversationID: String,
            recipientID: String?,
            accountUserID: String,
            loginSessionID: String,
        ) async throws(StorageError) -> EncryptedSendSnapshot? where Executor == UserStore {
            try await database.read { db in
                guard let conversation = try Conversation.fetchOne(db, key: conversationID),
                      conversation.status == 1 else {
                    return nil
                }
                let peerID: String
                switch conversation.category {
                case "CONTACT":
                    guard let ownerID = conversation.ownerID, !ownerID.isEmpty,
                          recipientID?.isEmpty != false || recipientID == ownerID else {
                        return nil
                    }
                    peerID = ownerID
                case "GROUP":
                    guard let recipientID, !recipientID.isEmpty,
                          try Participant.exists(db, key: ["conversation_id": conversationID, "user_id": recipientID]) else {
                        return nil
                    }
                    peerID = recipientID
                default:
                    return nil
                }
                
                // Older installations only have the desktop session in shared preferences.
                let desktop = try Property.fetchOne(db, key: Property.desktopSessionKey(loginID: loginSessionID))
                let rawExtensionID: String? = if let desktop {
                    desktop.value
                } else {
                    database.userDefaults.account[.extensionSession]
                }
                let extensionID = rawExtensionID.flatMap { $0.isEmpty ? nil : $0 }
                let remote = try ParticipantSession.fetchOne(
                    db,
                    sql: """
                    SELECT * FROM participant_session
                    WHERE conversation_id = ? AND user_id = ? AND NULLIF(public_key, '') IS NOT NULL
                    LIMIT 1
                    """,
                    arguments: [conversationID, peerID],
                )
                let desktopSession = try extensionID.flatMap {
                    try ParticipantSession.fetchOne(db, key: [
                        "conversation_id": conversationID,
                        "user_id": accountUserID,
                        "session_id": $0,
                    ])
                }
                return EncryptedSendSnapshot(
                    remoteSession: remote,
                    extensionSessionID: extensionID,
                    extensionSession: desktopSession,
                    sessionIDs: try String.fetchAll(
                        db,
                        sql: "SELECT session_id FROM participant_session WHERE conversation_id = ?",
                        arguments: [conversationID],
                    ),
                )
            }
        }
        
        public func fetchUnsent(
            conversationID: String,
            excludingSessionID: String,
        ) async throws(Executor.DatabaseFailure) -> [ParticipantSession] {
            try await database.read { db in
                try Self.fetchUnsent(db, conversationID: conversationID, excludingSessionID: excludingSessionID)
            }
        }
        
        public func fetchSessionIDs(conversationID: String) async throws(Executor.DatabaseFailure) -> [String] {
            try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: "SELECT session_id FROM participant_session WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
            }
        }
        
        public func fetchSignalSendSnapshot(
            conversationID: String,
            excludingSessionID: String,
        ) async throws(Executor.DatabaseFailure) -> SignalSendSnapshot {
            try await database.read { db in
                let sessionIDs = try String.fetchAll(
                    db,
                    sql: "SELECT session_id FROM participant_session WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
                let unsentSessions = try Self.fetchUnsent(
                    db,
                    conversationID: conversationID,
                    excludingSessionID: excludingSessionID,
                ).filter { !$0.sessionID.isEmpty }
                let hasAnyOtherSignalSession = try Int.fetchOne(
                    db,
                    sql: """
                    SELECT 1 FROM participant_session p
                    LEFT JOIN users u ON p.user_id = u.user_id
                    WHERE p.conversation_id = ?
                        AND p.session_id != ?
                        AND p.session_id != ''
                        AND ifnull(u.app_id, '') = ''
                    LIMIT 1
                    """,
                    arguments: [conversationID, excludingSessionID],
                ) != nil
                return SignalSendSnapshot(
                    sessionIDs: sessionIDs,
                    unsentSessions: unsentSessions,
                    hasAnyOtherSignalSession: hasAnyOtherSignalSession,
                )
            }
        }
        
        public func resetSentToServer(conversationID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE participant_session SET sent_to_server = NULL WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
            }
        }
        
        public func updateSentToServer(
            conversationID: String,
            userID: String,
            sessionID: String,
            status: Int?,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE participant_session
                    SET sent_to_server = ?
                    WHERE conversation_id = ? AND user_id = ? AND session_id = ?
                    """,
                    arguments: [status, conversationID, userID, sessionID],
                )
            }
        }
        
        public func upsertSentToServer(
            conversationID: String,
            userID: String,
            sessionID: String,
            status: Int?,
            createdAt: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE participant_session
                    SET sent_to_server = ?
                    WHERE conversation_id = ? AND user_id = ? AND session_id = ?
                    """,
                    arguments: [status, conversationID, userID, sessionID],
                )
                if db.changesCount == 0 {
                    try db.execute(
                        sql: """
                        INSERT INTO participant_session (
                            conversation_id, user_id, session_id, sent_to_server, created_at, public_key
                        ) VALUES (?, ?, ?, ?, ?, NULL)
                        """,
                        arguments: [conversationID, userID, sessionID, status, createdAt],
                    )
                }
            }
        }
        
        public func updateSentToServerBatch(
            conversationID: String,
            updates: [(userID: String, sessionID: String, status: Int?)],
        ) async throws(Executor.DatabaseFailure) {
            guard !updates.isEmpty else {
                return
            }
            try await database.write { db in
                for update in updates {
                    try db.execute(
                        sql: """
                        UPDATE participant_session
                        SET sent_to_server = ?
                        WHERE conversation_id = ? AND user_id = ? AND session_id = ?
                        """,
                        arguments: [update.status, conversationID, update.userID, update.sessionID],
                    )
                }
            }
        }
        
        package func restoreMobileSessions(_ sessions: [String: String]) async throws(Executor.DatabaseFailure) {
            let createdAt = DateFormatter.iso8601Full.string(from: Date())
            try await database.write { db in
                for (userID, sessionID) in sessions {
                    try db.execute(
                        sql: """
                        INSERT OR IGNORE INTO participant_session (conversation_id, user_id, session_id, created_at)
                        SELECT conversation_id, user_id, ?, ? FROM participants WHERE user_id = ?
                        """,
                        arguments: [sessionID, createdAt, userID],
                    )
                }
            }
        }
        
        public func resetAllSentToServer() async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(sql: "UPDATE participant_session SET sent_to_server = NULL")
            }
        }
        
        public func clearSentSenderKey(sessionID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(sql: "UPDATE participant_session SET sent_to_server = NULL")
                try db.execute(
                    sql: "DELETE FROM participant_session WHERE session_id = ?",
                    arguments: [sessionID],
                )
            }
        }
        
        public func replaceAll(
            conversationID: String,
            sessions: [ParticipantSession],
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM participant_session WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
                for session in sessions {
                    try session.save(db)
                }
            }
        }
        
        public func delete(sessionID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM participant_session WHERE session_id = ?",
                    arguments: [sessionID],
                )
            }
        }
        
        public func delete(
            userID: String,
            sessionID: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM participant_session WHERE user_id = ? AND session_id = ?",
                    arguments: [userID, sessionID],
                )
            }
        }
        
        public func delete(
            conversationID: String,
            userID: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM participant_session WHERE conversation_id = ? AND user_id = ?",
                    arguments: [conversationID, userID],
                )
            }
        }
        
        private static func fetchUnsent(
            _ db: Database,
            conversationID: String,
            excludingSessionID: String,
        ) throws -> [ParticipantSession] {
            try ParticipantSession.fetchAll(
                db,
                sql: """
                SELECT p.* FROM participant_session p
                LEFT JOIN users u ON p.user_id = u.user_id
                WHERE p.conversation_id = ?
                    AND p.session_id != ?
                    AND ifnull(u.app_id, '') = ''
                    AND ifnull(p.sent_to_server, '') = ''
                """,
                arguments: [conversationID, excludingSessionID],
            )
        }
        
    }
    
}
