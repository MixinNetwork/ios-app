import Foundation
import GRDB

extension UserStore {
    
    public typealias Apps = AppsTable<UserStore>
    
    public struct AppsTable<Executor: UserDatabaseExecutor>: Sendable {
        
        package let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func fetchUpdatedAt(appID: String) async throws(Executor.DatabaseFailure) -> String? {
            try await database.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT updated_at FROM apps WHERE app_id = ? LIMIT 1",
                    arguments: [appID],
                )
            }
        }
        
        public func exists(id appID: String) async throws(Executor.DatabaseFailure) -> Bool {
            try await database.read { db in
                try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM apps WHERE app_id = ? LIMIT 1",
                    arguments: [appID],
                ) != nil
            }
        }
        
        public func save(
            appID: String,
            appNumber: String,
            redirectURI: String,
            name: String,
            category: String?,
            iconURL: String,
            capabilities: [String]?,
            resourcePatterns: [String]?,
            homeURI: String,
            creatorID: String,
            updatedAt: String?,
        ) async throws(Executor.DatabaseFailure) {
            let app = UserApp(
                appID: appID,
                appNumber: appNumber,
                redirectURI: redirectURI,
                name: name,
                category: category,
                iconURL: iconURL,
                capabilities: capabilities,
                resourcePatterns: resourcePatterns,
                homeURI: homeURI,
                creatorID: creatorID,
                updatedAt: updatedAt,
            )
            try await database.write { db in
                try app.save(in: db)
            }
        }
        
    }
    
}

extension UserStore.Chat {
    
    package func app<T: FetchableRecord>(_ type: T.Type, id: String) throws -> T? {
        try T.fetchOne(db, sql: "SELECT * FROM apps WHERE app_id = ?", arguments: [id])
    }
    
    public func app<T: FetchableRecord>(_ type: T.Type, userID: String) throws -> T? {
        try T.fetchOne(
            db,
            sql: "SELECT a.* FROM apps a JOIN users u ON a.app_id = u.app_id WHERE u.user_id = ?",
            arguments: [userID],
        )
    }
    
    package func bots<T: FetchableRecord>(_ type: T.Type, conversationID: String) throws -> [T] {
        try T.fetchAll(
            db,
            sql: """
            SELECT a.* FROM participants p JOIN users u ON p.user_id = u.user_id
            JOIN apps a ON a.app_id = u.app_id WHERE p.conversation_id = ?
            """,
            arguments: [conversationID],
        )
    }
    
}
