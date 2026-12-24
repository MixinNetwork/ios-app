import Foundation
import GRDB

extension UserStore {
    
    public typealias Participants = ParticipantsTable<UserStore>
    
    public struct ParticipantsTable<Executor: UserDatabaseExecutor>: Sendable {
        
        package let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func fetchGroupIconParticipants<T: FetchableRecord & Sendable>(
            _ type: T.Type,
            conversationID: String,
        ) async throws(Executor.DatabaseFailure) -> [T] {
            try await database.read { db in
                try T.fetchAll(
                    db,
                    sql: """
                    SELECT u.user_id AS userId, u.full_name AS userFullName, IFNULL(u.avatar_url, '') AS userAvatarUrl
                    FROM participants p JOIN users u ON u.user_id = p.user_id
                    WHERE p.conversation_id = ? AND IFNULL(u.full_name, '') <> ''
                    ORDER BY p.created_at ASC LIMIT 4
                    """,
                    arguments: [conversationID],
                )
            }
        }
        
        public func isAdmin(
            conversationID: String,
            userID: String,
        ) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.readChat { try $0.isAdmin(conversationID: conversationID, userID: userID) }
        }
        
        public func save(_ participant: Participant) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try participant.save(db)
            }
        }
        
        package func fetchForConversationCreation(conversationID: String) async throws(Executor.DatabaseFailure) -> [Participant] {
            try await database.read { db in
                // Legacy CreateConversationJob takes at most 50 participants before excluding self.
                // Keep IDs whose user profiles are still pending on disk.
                try Participant.fetchAll(
                    db,
                    sql: """
                    SELECT p.* FROM participants p LEFT JOIN users u USING (user_id)
                    WHERE p.conversation_id = ? AND (u.identity_number > '0' OR u.user_id IS NULL)
                    LIMIT 50
                    """,
                    arguments: [conversationID],
                )
            }
        }
        
        public func fetch(conversationID: String) async throws(Executor.DatabaseFailure) -> [Participant] {
            try await database.read { db in
                try Participant.fetchAll(
                    db,
                    sql: "SELECT * FROM participants WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
            }
        }
        
        public func fetch(
            conversationID: String,
            userID: String,
        ) async throws(Executor.DatabaseFailure) -> Participant? {
            try await database.read { db in
                try Participant.fetchOne(
                    db,
                    sql: """
                    SELECT * FROM participants
                    WHERE conversation_id = ? AND user_id = ?
                    LIMIT 1
                    """,
                    arguments: [conversationID, userID],
                )
            }
        }
        
        public func replaceAll(
            conversationID: String,
            participants: [Participant],
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM participants WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
                for participant in participants {
                    try participant.save(db)
                }
            }
        }
        
        public func delete(
            conversationID: String,
            userID: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM participants WHERE conversation_id = ? AND user_id = ?",
                    arguments: [conversationID, userID],
                )
            }
        }
        
        public func updateRole(
            conversationID: String,
            userID: String,
            role: String,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    UPDATE participants
                    SET role = ?
                    WHERE conversation_id = ? AND user_id = ?
                    """,
                    arguments: [role, conversationID, userID],
                )
            }
        }
        
        public func randomSuccessConversationID(userID: String) async throws(Executor.DatabaseFailure) -> String? {
            try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: """
                    SELECT p.conversation_id
                    FROM participants p, conversations c
                    WHERE p.user_id = ? AND p.conversation_id = c.conversation_id AND c.status = 1
                    LIMIT 1
                    """,
                    arguments: [userID],
                )
            }
        }
        
    }
    
}

extension UserStore.Chat {
    
    public func messengerParticipantIDs(conversationID: String) throws -> Set<String> {
        try String.fetchSet(
            db,
            sql: """
            SELECT p.user_id FROM participants p JOIN users u ON u.user_id = p.user_id
            WHERE p.conversation_id = ? AND u.identity_number > '0'
            """,
            arguments: [conversationID],
        )
    }
    
    public func participants<T: FetchableRecord>(_ type: T.Type, conversationID: String) throws -> [T] {
        try T.fetchAll(
            db,
            sql: """
            SELECT u.*, a.creator_id AS appCreatorId, p.role FROM participants p
            JOIN users u ON u.user_id = p.user_id LEFT JOIN apps a ON a.app_id = u.app_id
            WHERE p.conversation_id = ? ORDER BY p.created_at DESC
            """,
            arguments: [conversationID],
        )
    }
    
    public func isAdmin(conversationID: String, userID: String) throws -> Bool {
        try Int.fetchOne(
            db,
            sql: "SELECT 1 FROM participants WHERE conversation_id = ? AND user_id = ? AND role IN ('OWNER', 'ADMIN')",
            arguments: [conversationID, userID],
        ) != nil
    }
    
}
