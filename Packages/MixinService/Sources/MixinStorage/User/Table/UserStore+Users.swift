import Foundation
import GRDB
import MixinFoundation

private let hasProfileData = """
    (NULLIF(app_id, '') IS NULL OR EXISTS (
        SELECT 1 FROM apps WHERE apps.app_id = users.app_id
    ))
    """

extension UserStore.Users {
    
    public static let didUpdateNotification = Notification.Name("one.mixin.services.UserDAO.UsersDidUpdate")
    public static let userIDsUserInfoKey = "ids"
    
}

extension UserStore {
    
    public typealias Users = UsersTable<UserStore>
    
    public struct UsersTable<Executor: UserDatabaseExecutor>: Sendable {
        
        package let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func save(_ user: User) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try user.save(db)
            }
        }
        
        public func saveBatch(_ users: [User]) async throws(Executor.DatabaseFailure) {
            guard !users.isEmpty else {
                return
            }
            try await database.write { db in
                for user in users {
                    try user.save(db)
                }
            }
        }
        
        public func insertSystemUserIfAbsent() async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    INSERT OR IGNORE INTO users (
                        user_id, full_name, biography, identity_number, avatar_url, phone,
                        is_verified, mute_until, app_id, relationship, created_at, is_scam,
                        is_deactivated, membership
                    ) VALUES ('00000000-0000-0000-0000-000000000000', '0', '', '0', NULL, NULL, 0, NULL, NULL, '', NULL, 0, 0, NULL)
                    """,
                )
            }
        }
        
        public func upsertBatchPreservingDeactivated(
            _ users: [User],
        ) async throws(Executor.DatabaseFailure) {
            try await upsertProfiles(users: users, apps: [])
        }
        
        package func upsertProfiles(
            users: [User],
            apps: [UserApp],
        ) async throws(Executor.DatabaseFailure) {
            guard !users.isEmpty else {
                return
            }
            try await database.write { db in
                for user in users {
                    try db.execute(
                        sql: """
                        INSERT INTO users (
                            user_id, full_name, biography, identity_number, avatar_url, phone,
                            is_verified, mute_until, app_id, relationship, created_at, is_scam,
                            is_deactivated, membership
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(user_id) DO UPDATE SET
                            full_name = excluded.full_name,
                            biography = excluded.biography,
                            identity_number = excluded.identity_number,
                            avatar_url = excluded.avatar_url,
                            phone = excluded.phone,
                            is_verified = excluded.is_verified,
                            mute_until = excluded.mute_until,
                            app_id = excluded.app_id,
                            relationship = excluded.relationship,
                            created_at = excluded.created_at,
                            is_scam = excluded.is_scam,
                            membership = excluded.membership
                        """,
                        arguments: [
                            user.userID,
                            user.fullName,
                            user.biography,
                            user.identityNumber,
                            user.avatarURL,
                            user.phone,
                            user.isVerified,
                            user.muteUntil,
                            user.appID,
                            user.relationship,
                            user.createdAt,
                            user.isScam,
                            user.isDeactivated,
                            user.membership,
                        ],
                    )
                    try db.execute(
                        sql: "UPDATE participants SET status = 1 WHERE user_id = ? AND status = 0",
                        arguments: [user.userID],
                    )
                }
                for app in apps {
                    try app.save(in: db)
                }
            }
            let userIDs = users.map(\.userID)
            await MainActor.run {
                NotificationCenter.default.post(
                    name: UserStore.Users.didUpdateNotification,
                    object: nil,
                    userInfo: [UserStore.Users.userIDsUserInfoKey: userIDs],
                )
            }
        }
        
        public func userExists(id userID: String) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM users WHERE user_id = ? LIMIT 1",
                    arguments: [userID],
                ) != nil
            }
        }
        
        package func userExists(id userID: String) throws(StorageError) -> Bool where Executor == UserStore {
            try database.readSync { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM users WHERE user_id = ? LIMIT 1",
                    arguments: [userID],
                ) != nil
            }
        }
        
        package func pendingSyncIDs() async throws(Executor.DatabaseFailure) -> [String] {
            try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: "SELECT user_id FROM jobs WHERE job_id GLOB ?",
                    arguments: [Jobs.IncomingSync.user.jobIDPrefix + "*"],
                )
            }
        }
        
        package func setSyncPending(_ pending: Bool, ids: [String]) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                let action = Jobs.IncomingSync.user
                for id in ids {
                    let jobID = action.jobID(for: id)
                    if pending {
                        try db.execute(
                            sql: """
                            INSERT OR IGNORE INTO jobs (job_id, priority, action, user_id)
                            SELECT ?, 0, ?, ? WHERE NOT EXISTS (
                                SELECT 1 FROM users WHERE user_id = ? AND \(hasProfileData)
                            )
                            """,
                            arguments: [jobID, action.rawValue, id, id],
                        )
                    } else {
                        try db.execute(sql: "DELETE FROM jobs WHERE job_id = ?", arguments: [jobID])
                    }
                }
            }
        }
        
        public func fetchMissingUserIDs(among userIDs: [String]) async throws(Executor.DatabaseFailure) -> [String] {
            guard !userIDs.isEmpty else {
                return []
            }
            let uniqueIDs = Array(Set(userIDs))
            let placeholders = Array(repeating: "?", count: uniqueIDs.count).joined(separator: ", ")
            let existingIDs = try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: "SELECT user_id FROM users WHERE user_id IN (\(placeholders)) AND \(hasProfileData)",
                    arguments: StatementArguments(uniqueIDs),
                )
            }
            let existingSet = Set(existingIDs)
            return uniqueIDs.filter { !existingSet.contains($0) }
        }
        
        public func fetchFullNames(userIDs: [String]) async throws(Executor.DatabaseFailure) -> [String: String] {
            guard !userIDs.isEmpty else {
                return [:]
            }
            let uniqueIDs = Array(Set(userIDs))
            let placeholders = Array(repeating: "?", count: uniqueIDs.count).joined(separator: ", ")
            return try await database.read { db in
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT user_id, full_name FROM users WHERE user_id IN (\(placeholders))",
                    arguments: StatementArguments(uniqueIDs),
                )
                var result: [String: String] = [:]
                for row in rows {
                    if let id: String = row["user_id"], let name: String = row["full_name"] {
                        result[id] = name
                    }
                }
                return result
            }
        }
        
        public func fetchFullNamesSync(userIDs: [String]) throws(StorageError) -> [String: String] where Executor == UserStore {
            guard !userIDs.isEmpty else {
                return [:]
            }
            let uniqueIDs = Array(Set(userIDs))
            let placeholders = Array(repeating: "?", count: uniqueIDs.count).joined(separator: ", ")
            return try database.readSync { db in
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT user_id, full_name FROM users WHERE user_id IN (\(placeholders))",
                    arguments: StatementArguments(uniqueIDs),
                )
                var result: [String: String] = [:]
                for row in rows {
                    if let id: String = row["user_id"], let name: String = row["full_name"] {
                        result[id] = name
                    }
                }
                return result
            }
        }
        
        public func fetchMentionsMap(identityNumbers: [String]) async throws(Executor.DatabaseFailure) -> [String: String] {
            guard !identityNumbers.isEmpty else {
                return [:]
            }
            let placeholders = Array(repeating: "?", count: identityNumbers.count).joined(separator: ", ")
            return try await database.read { db in
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT identity_number, full_name FROM users WHERE identity_number IN (\(placeholders))",
                    arguments: StatementArguments(identityNumbers),
                )
                var result: [String: String] = [:]
                for row in rows {
                    if let number: String = row["identity_number"], let name: String = row["full_name"] {
                        result[number] = name
                    }
                }
                return result
            }
        }
        
        public func fetchMentionsMapSync(identityNumbers: [String]) throws(StorageError) -> [String: String] where Executor == UserStore {
            guard !identityNumbers.isEmpty else {
                return [:]
            }
            let placeholders = Array(repeating: "?", count: identityNumbers.count).joined(separator: ", ")
            return try database.readSync { db in
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT identity_number, full_name FROM users WHERE identity_number IN (\(placeholders))",
                    arguments: StatementArguments(identityNumbers),
                )
                var result: [String: String] = [:]
                for row in rows {
                    if let number: String = row["identity_number"], let name: String = row["full_name"] {
                        result[number] = name
                    }
                }
                return result
            }
        }
        
        public func fetch(id userID: String) async throws(Executor.DatabaseFailure) -> User? {
            try await database.read { db in
                try User
                    .filter(Column("user_id") == userID)
                    .fetchOne(db)
            }
        }
        
        public func fetchAll() async throws(Executor.DatabaseFailure) -> [User] {
            try await database.read { db in
                try User.fetchAll(db)
            }
        }
        
        public func searchableApps(
            userIDs: [String]?,
            recentAppIDs: [String],
        ) async throws(Executor.DatabaseFailure) -> [User] {
            try await database.read { db in
                var query: SQL = """
                    SELECT u.* FROM users u JOIN apps a ON a.app_id = u.app_id
                    WHERE u.relationship = 'FRIEND'
                    """
                if let userIDs {
                    query.append(literal: " AND u.user_id IN \(userIDs)")
                } else {
                    query.append(literal: " ORDER BY u.is_verified DESC, a.app_id IN \(recentAppIDs) DESC LIMIT 1000")
                }
                return try User.fetchAll(db, SQLRequest<User>(literal: query))
            }
        }
        
        public func fetchContacts() async throws(Executor.DatabaseFailure) -> [User] {
            try await database.read { db in
                try User.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM users
                    WHERE relationship = 'FRIEND' AND identity_number > '0'
                    ORDER BY created_at DESC
                    """,
                )
            }
        }
        
        public func fetchUserIDs(identityNumbers: [String]) async throws(Executor.DatabaseFailure) -> [String] {
            guard !identityNumbers.isEmpty else {
                return []
            }
            let placeholders = Array(repeating: "?", count: identityNumbers.count).joined(separator: ", ")
            return try await database.read { db in
                try String.fetchAll(
                    db,
                    sql: "SELECT user_id FROM users WHERE identity_number IN (\(placeholders))",
                    arguments: StatementArguments(identityNumbers),
                )
            }
        }
        
        public func fetchParticipantUserID(
            conversationID: String,
            identityNumber: String,
        ) async throws(Executor.DatabaseFailure) -> String? {
            try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: """
                    SELECT p.user_id
                    FROM participants p
                    INNER JOIN users u ON u.user_id = p.user_id
                    WHERE p.conversation_id = ? AND u.identity_number = ?
                    LIMIT 1
                    """,
                    arguments: [conversationID, identityNumber],
                )
            }
        }
        
        package func fetchParticipantApp(
            conversationID: String,
            identityNumber: String,
        ) async throws(Executor.DatabaseFailure) -> (userID: String, supportsEncryption: Bool?)? {
            try await database.read { db in
                guard let row = try Row.fetchOne(
                    db,
                    sql: """
                    SELECT p.user_id, CAST(a.capabilites AS BLOB) AS capabilites,
                           NULLIF(u.app_id, '') IS NOT NULL AND a.app_id IS NULL AS missing_app
                    FROM participants p
                    JOIN users u ON u.user_id = p.user_id
                    LEFT JOIN apps a ON a.app_id = COALESCE(NULLIF(u.app_id, ''), p.user_id)
                    WHERE p.conversation_id = ? AND u.identity_number = ?
                    """,
                    arguments: [conversationID, identityNumber],
                ) else {
                    return nil
                }
                if row["missing_app"] as Bool {
                    return (row["user_id"], nil)
                }
                let data: Data? = row["capabilites"]
                let capabilities = try data.map { try JSONDecoder().decode([String].self, from: $0) }
                return (row["user_id"], capabilities?.contains("ENCRYPTED") == true)
            }
        }
        
        package func fetchContactEncryptionSupport(
            userID: String,
        ) async throws(Executor.DatabaseFailure) -> (isBot: Bool, supportsEncryption: Bool)? {
            try await database.read { db in
                guard let row = try Row.fetchOne(
                    db,
                    sql: """
                    SELECT u.identity_number, CAST(a.capabilites AS BLOB) AS capabilites
                    FROM users u
                    LEFT JOIN apps a ON a.app_id = COALESCE(NULLIF(u.app_id, ''), u.user_id)
                    WHERE u.user_id = ?
                    LIMIT 1
                    """,
                    arguments: [userID],
                ) else {
                    return nil
                }
                let identityNumber: String = row["identity_number"] ?? "0"
                let isBot = User.isBot(identityNumber: identityNumber)
                let data: Data? = row["capabilites"]
                let capabilities = try data.map { try JSONDecoder().decode([String].self, from: $0) }
                return (isBot: isBot, supportsEncryption: capabilities?.contains("ENCRYPTED") == true)
            }
        }
        
        public func delete(id userID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                _ = try User
                    .filter(Column("user_id") == userID)
                    .deleteAll(db)
            }
        }
        
    }
    
}

extension UserStore.Chat {
    
    public func user<T: FetchableRecord>(_ type: T.Type, id: String) throws -> T? {
        try T.fetchOne(
            db,
            sql: """
            SELECT u.*, a.creator_id AS appCreatorId FROM users u
            LEFT JOIN apps a ON a.app_id = u.app_id WHERE u.user_id = ?
            """,
            arguments: [id],
        )
    }
    
    public func users<T: FetchableRecord>(_ type: T.Type, ids: [String]) throws -> [T] {
        guard !ids.isEmpty else {
            return []
        }
        let query: SQL = """
            SELECT u.*, a.creator_id AS appCreatorId FROM users u
            LEFT JOIN apps a ON a.app_id = u.app_id WHERE u.user_id IN \(ids)
            """
        return try T.fetchAll(db, SQLRequest<T>(literal: query))
    }
    
    package func blockedUsers<T: FetchableRecord>(_ type: T.Type) throws -> [T] {
        try T.fetchAll(
            db,
            sql: """
            SELECT u.*, a.creator_id AS appCreatorId FROM users u
            LEFT JOIN apps a ON a.app_id = u.app_id WHERE u.relationship = 'BLOCKING'
            """,
        )
    }
    
    public func contacts<T: FetchableRecord>(_ type: T.Type) throws -> [T] {
        try T.fetchAll(
            db,
            sql: """
            SELECT u.*, a.creator_id AS appCreatorId FROM users u
            LEFT JOIN apps a ON a.app_id = u.app_id
            WHERE u.relationship = 'FRIEND' AND u.identity_number > '0' ORDER BY u.created_at DESC
            """,
        )
    }
    
    public func contactsWithoutApp<T: FetchableRecord>(_ type: T.Type, limit: Int?) throws -> [T] {
        try T.fetchAll(
            db,
            sql: """
            SELECT u.*, a.creator_id AS appCreatorId FROM users u
            LEFT JOIN apps a ON a.app_id = u.app_id
            WHERE u.app_id IS NULL AND u.relationship = 'FRIEND' AND u.identity_number > '0'
            ORDER BY u.created_at DESC
            LIMIT :limit
            """,
            arguments: ["limit": limit ?? -1],
        )
    }
    
    public func contactsWithoutAppCount() throws -> Int {
        try Int.fetchOne(
            db,
            sql: """
            SELECT COUNT(*) FROM users
            WHERE app_id IS NULL AND relationship = 'FRIEND' AND identity_number > '0'
            """,
        ) ?? 0
    }
    
    public func friendAppUsers(limit: Int?) throws -> [User] {
        try User.fetchAll(
            db,
            sql: """
            SELECT u.* FROM apps a, users u
            WHERE a.app_id = u.app_id AND u.relationship = 'FRIEND'
            ORDER BY a.updated_at DESC
            LIMIT :limit
            """,
            arguments: ["limit": limit ?? -1],
        )
    }
    
    public func friendAppUsersCount() throws -> Int {
        try Int.fetchOne(
            db,
            sql: """
            SELECT COUNT(*) FROM apps a, users u
            WHERE a.app_id = u.app_id AND u.relationship = 'FRIEND'
            """,
        ) ?? 0
    }
    
    public func appUsers<T: FetchableRecord>(
        _ type: T.Type,
        keyword: String,
        limit: Int?,
    ) throws -> [T] {
        try T.fetchAll(
            db,
            sql: """
            SELECT u.*, a.creator_id AS appCreatorId FROM users u
            LEFT JOIN apps a ON a.app_id = u.app_id
            WHERE u.relationship = 'FRIEND'
                AND u.app_id IS NOT NULL
                AND u.identity_number > '0'
                AND (u.full_name LIKE :pattern ESCAPE '/'
                    OR u.identity_number LIKE :pattern ESCAPE '/'
                    OR u.phone LIKE :pattern ESCAPE '/')
            ORDER BY (u.identity_number = :raw COLLATE NOCASE OR u.full_name = :raw COLLATE NOCASE) DESC
            LIMIT :limit
            """,
            arguments: ["pattern": "%\(keyword.sqlEscaped)%", "raw": keyword, "limit": limit ?? -1],
        )
    }
    
    package func searchContacts<T: FetchableRecord>(
        _ type: T.Type,
        keyword: String,
        limit: Int?,
    ) throws -> [T] {
        try T.fetchAll(
            db,
            sql: """
            SELECT u.*, a.creator_id AS appCreatorId FROM users u
            LEFT JOIN apps a ON a.app_id = u.app_id
            WHERE u.relationship = 'FRIEND' AND u.identity_number > '0'
                AND (u.full_name LIKE :pattern ESCAPE '/' OR u.identity_number LIKE :pattern ESCAPE '/'
                    OR u.phone LIKE :pattern ESCAPE '/')
            ORDER BY (u.identity_number = :raw COLLATE NOCASE OR u.full_name = :raw COLLATE NOCASE) DESC
            LIMIT :limit
            """,
            arguments: ["pattern": "%\(keyword.sqlEscaped)%", "raw": keyword, "limit": limit ?? -1],
        )
    }
    
    package func appUsers<T: FetchableRecord>(_ type: T.Type, ids: [String]) throws -> [T] {
        let query: SQL = """
            SELECT u.*, a.creator_id AS appCreatorId FROM apps a
            JOIN users u ON u.user_id = a.app_id WHERE a.app_id IN \(ids)
            """
        return try T.fetchAll(db, SQLRequest<T>(literal: query))
    }
    
    package func mentionCandidates<T: FetchableRecord>(
        _ type: T.Type,
        conversationID: String,
        userID: String,
        keyword: String?,
        since: String,
    ) throws -> [T] {
        guard let keyword, !keyword.isEmpty else {
            return try T.fetchAll(
                db,
                sql: """
                SELECT u.*, a.creator_id AS appCreatorId FROM users u LEFT JOIN apps a ON u.app_id = a.app_id
                WHERE u.relationship = 'FRIEND' AND u.identity_number > '0' ORDER BY u.created_at DESC LIMIT 20
                """,
            )
        }
        return try T.fetchAll(
            db,
            sql: """
            SELECT u.* FROM users u
            WHERE (u.user_id IN (SELECT user_id FROM messages WHERE conversation_id = ? AND created_at > ?)
                OR u.relationship = 'FRIEND')
            AND u.user_id != ? AND u.identity_number != '0'
            AND (u.full_name LIKE '%' || ? || '%' ESCAPE '/' OR u.identity_number LIKE '%' || ? || '%' ESCAPE '/')
            ORDER BY CASE u.relationship WHEN 'FRIEND' THEN 1 ELSE 2 END,
                u.relationship OR u.full_name = ? COLLATE NOCASE OR u.identity_number = ? COLLATE NOCASE DESC
            """,
            arguments: [conversationID, since, userID, keyword, keyword, keyword, keyword],
        )
    }
    
}
