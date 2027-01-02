import Foundation
import GRDB

extension UserStore.Users {
    
    public static let favoriteAppsDidChangeNotification = Notification.Name("one.mixin.services.FavoriteAppsDAO.FavoriteAppsDidChange")
    
}

extension UserStore.UsersTable {
    
    public func favoriteApps(userID: String) async throws(Executor.DatabaseFailure) -> [User] {
        try await database.read { db in
            try User.fetchAll(
                db,
                sql: """
                SELECT u.* FROM favorite_apps f
                JOIN users u ON u.user_id = f.app_id
                WHERE f.user_id = ?
                ORDER BY f.created_at ASC
                """,
                arguments: [userID],
            )
        }
    }
    
    public func fetchAppFriends(excludingAppIDs appIDs: [String]) async throws(Executor.DatabaseFailure) -> [User] {
        let placeholders = Array(repeating: "?", count: appIDs.count).joined(separator: ", ")
        return try await database.read { db in
            try User.fetchAll(
                db,
                sql: """
                SELECT * FROM users
                WHERE relationship = 'FRIEND' AND app_id IS NOT NULL
                    AND app_id NOT IN (\(placeholders))
                """,
                arguments: StatementArguments(appIDs),
            )
        }
    }
    
    public func replaceFavoriteApps(
        userID: String,
        apps: [(id: String, createdAt: String)],
    ) async throws(Executor.DatabaseFailure) {
        try await database.write { db in
            try db.execute(sql: "DELETE FROM favorite_apps WHERE user_id = ?", arguments: [userID])
            for app in apps {
                try db.execute(
                    sql: "INSERT INTO favorite_apps (user_id, app_id, created_at) VALUES (?, ?, ?)",
                    arguments: [userID, app.id, app.createdAt],
                )
            }
        }
        await MainActor.run {
            NotificationCenter.default.post(name: UserStore.Users.favoriteAppsDidChangeNotification, object: nil)
        }
    }
    
    public func updateFavoriteApp(
        userID: String,
        appID: String,
        createdAt: String?,
    ) async throws(Executor.DatabaseFailure) {
        try await database.write { db in
            if let createdAt {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO favorite_apps (user_id, app_id, created_at) VALUES (?, ?, ?)",
                    arguments: [userID, appID, createdAt],
                )
            } else {
                try db.execute(
                    sql: "DELETE FROM favorite_apps WHERE user_id = ? AND app_id = ?",
                    arguments: [userID, appID],
                )
            }
        }
        await MainActor.run {
            NotificationCenter.default.post(name: UserStore.Users.favoriteAppsDidChangeNotification, object: nil)
        }
    }
    
}

extension UserStore.Chat {
    
    public func favoriteApps<T: FetchableRecord>(_ type: T.Type, userID: String) throws -> [T] {
        try T.fetchAll(
            db,
            sql: """
            SELECT a.* FROM favorite_apps f JOIN apps a ON a.app_id = f.app_id
            WHERE f.user_id = ? ORDER BY f.created_at
            """,
            arguments: [userID],
        )
    }
    
    public func favoriteAppUsers(userID: String) throws -> [User] {
        try User.fetchAll(
            db,
            sql: """
            SELECT u.* FROM favorite_apps f
            JOIN users u ON u.user_id = f.app_id
            WHERE f.user_id = ?
            ORDER BY f.created_at ASC
            """,
            arguments: [userID],
        )
    }
    
}
