import Foundation
import GRDB

extension UserStore {
    
    public typealias Circles = CirclesTable<UserStore>
    
    public struct CircleSummary: Sendable, FetchableRecord, Decodable {
        public let circleID: String
        public let name: String
        public let conversationCount: Int
        public let containsConversation: Bool
    }
    
    public struct CircleListItem: Sendable, FetchableRecord, Decodable {
        public let circleID: String
        public let name: String
        public let conversationCount: Int
        public let unreadCount: Int
    }
    
    public struct CirclesTable<Executor: UserDatabaseExecutor>: Sendable {
        
        public typealias Summary = CircleSummary
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func fetchList() async throws(Executor.DatabaseFailure) -> (items: [CircleListItem], unreadCount: Int) {
            try await database.read { db in
                let unreadCount = try Int.fetchOne(
                    db,
                    sql: "SELECT IFNULL(SUM(unseen_message_count), 0) FROM conversations WHERE category IS NOT NULL",
                ) ?? 0
                let items = try CircleListItem.fetchAll(
                    db,
                    sql: """
                    SELECT c.circle_id AS circleID, c.name, COUNT(cc.circle_id) AS conversationCount,
                           IFNULL(SUM(conv.unseen_message_count), 0) AS unreadCount
                    FROM circles c LEFT JOIN circle_conversations cc ON cc.circle_id = c.circle_id
                    LEFT JOIN conversations conv ON conv.conversation_id = cc.conversation_id
                    GROUP BY c.circle_id ORDER BY c.created_at ASC
                    """,
                )
                return (items, unreadCount)
            }
        }
        
        public func members(circleID: String) async throws(Executor.DatabaseFailure) -> [CircleMember] {
            try await database.read { db in
                try CircleMember.fetchAll(
                    db,
                    sql: """
                    SELECT cc.conversation_id, cc.user_id, IFNULL(c.category, 'CONTACT') AS category,
                           CASE WHEN c.category = 'GROUP' THEN c.name ELSE u.full_name END AS name,
                           CASE WHEN c.category = 'GROUP' THEN c.icon_url ELSE u.avatar_url END AS icon_url,
                           u.identity_number, u.phone, u.is_verified, u.membership
                    FROM circle_conversations cc
                    LEFT JOIN conversations c ON c.conversation_id = cc.conversation_id
                    LEFT JOIN users u ON u.user_id = cc.user_id
                    WHERE cc.circle_id = ?
                    """,
                    arguments: [circleID],
                )
            }
        }
        
        public func delete(id: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(sql: "DELETE FROM circle_conversations WHERE circle_id = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM circles WHERE circle_id = ?", arguments: [id])
            }
        }
        
        public func summaries(conversationID: String, userID: String?) async throws(Executor.DatabaseFailure) -> [Summary] {
            try await database.read { db in
                try Summary.fetchAll(
                    db,
                    sql: """
                    SELECT c.circle_id AS circleID, c.name, COUNT(cc.circle_id) AS conversationCount,
                           MAX(CASE WHEN cc.conversation_id = ? OR cc.user_id = ? THEN 1 ELSE 0 END) AS containsConversation
                    FROM circles c LEFT JOIN circle_conversations cc ON cc.circle_id = c.circle_id
                    GROUP BY c.circle_id ORDER BY c.created_at ASC
                    """,
                    arguments: [conversationID, userID],
                )
            }
        }
        
        public func removeMembership(
            circleID: String,
            conversationID: String,
            userID: String?,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    DELETE FROM circle_conversations
                    WHERE circle_id = ? AND (conversation_id = ? OR user_id = ?)
                    """,
                    arguments: [circleID, conversationID, userID],
                )
            }
        }
        
        public func save(_ circle: Circle) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try circle.save(db)
            }
        }
        
        public func saveMemberships(
            _ memberships: [(circleID: String, conversationID: String, userID: String?, createdAt: String)],
        ) async throws(Executor.DatabaseFailure) {
            try await updateMemberships(memberships, removing: [])
        }
        
        public func updateMemberships(
            _ memberships: [(circleID: String, conversationID: String, userID: String?, createdAt: String)],
            removing removals: [(circleID: String, conversationID: String)],
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                for entry in memberships {
                    try db.execute(
                        sql: """
                        INSERT INTO circle_conversations (circle_id, conversation_id, user_id, created_at)
                        VALUES (?, ?, ?, ?)
                        ON CONFLICT (conversation_id, circle_id) DO UPDATE SET
                            user_id = excluded.user_id, created_at = excluded.created_at
                        """,
                        arguments: [entry.circleID, entry.conversationID, entry.userID, entry.createdAt],
                    )
                }
                for entry in removals {
                    try db.execute(
                        sql: "DELETE FROM circle_conversations WHERE circle_id = ? AND conversation_id = ?",
                        arguments: [entry.circleID, entry.conversationID],
                    )
                }
            }
        }
        
        public func circleExists(id circleID: String) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM circles WHERE circle_id = ? LIMIT 1",
                    arguments: [circleID],
                ) != nil
            }
        }
        
        public func fetch(id circleID: String) async throws(Executor.DatabaseFailure) -> Circle? {
            try await database.read { db in
                try Circle.fetchOne(
                    db,
                    sql: "SELECT * FROM circles WHERE circle_id = ? LIMIT 1",
                    arguments: [circleID],
                )
            }
        }
        
        public func fetchAll() async throws(Executor.DatabaseFailure) -> [Circle] {
            try await database.read { db in
                try Circle.fetchAll(
                    db,
                    sql: "SELECT * FROM circles ORDER BY created_at ASC",
                )
            }
        }
        
        public func fetchConversationIDs(circleID: String) async throws(Executor.DatabaseFailure) -> [String] {
            try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: "SELECT conversation_id FROM circle_conversations WHERE circle_id = ?",
                    arguments: [circleID],
                )
            }
        }
        
        public func updateConversationCircles(
            conversationID: String,
            circles: [(circleID: String, createdAt: String)],
        ) async throws(Executor.DatabaseFailure) -> [String] {
            try await database.write { db in
                let circleIDs = circles.map(\.circleID)
                var missingCircleIDs: [String] = []
                if !circleIDs.isEmpty {
                    let uniqueIDs = Array(Set(circleIDs))
                    let placeholders = Array(repeating: "?", count: uniqueIDs.count)
                        .joined(separator: ", ")
                    let existingIDs = Set(
                        try String.fetchAll(
                            db,
                            sql: "SELECT circle_id FROM circles WHERE circle_id IN (\(placeholders))",
                            arguments: StatementArguments(uniqueIDs),
                        ),
                    )
                    missingCircleIDs = uniqueIDs.filter { !existingIDs.contains($0) }
                }
                
                var existingByCircleID: [String: (userID: String?, pinTime: String?)] = [:]
                if !circleIDs.isEmpty {
                    let placeholders = Array(repeating: "?", count: circleIDs.count)
                        .joined(separator: ", ")
                    var arguments: [any DatabaseValueConvertible] = [conversationID]
                    arguments.append(contentsOf: circleIDs)
                    let rows = try Row.fetchAll(
                        db,
                        sql: """
                        SELECT circle_id, user_id, pin_time
                        FROM circle_conversations
                        WHERE conversation_id = ? AND circle_id IN (\(placeholders))
                        """,
                        arguments: StatementArguments(arguments),
                    )
                    for row in rows {
                        if let circleID: String = row["circle_id"] {
                            existingByCircleID[circleID] = (
                                userID: row["user_id"],
                                pinTime: row["pin_time"],
                            )
                        }
                    }
                }
                
                try db.execute(
                    sql: "DELETE FROM circle_conversations WHERE conversation_id = ?",
                    arguments: [conversationID],
                )
                for circle in circles {
                    let preserved = existingByCircleID[circle.circleID]
                    try db.execute(
                        sql: """
                        INSERT OR REPLACE INTO circle_conversations (
                            circle_id, conversation_id, user_id, created_at, pin_time
                        ) VALUES (?, ?, ?, ?, ?)
                        """,
                        arguments: [
                            circle.circleID,
                            conversationID,
                            preserved?.userID,
                            circle.createdAt,
                            preserved?.pinTime,
                        ],
                    )
                }
                return missingCircleIDs
            }
        }
        
    }
    
}
