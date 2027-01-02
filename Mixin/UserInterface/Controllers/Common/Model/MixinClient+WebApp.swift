import Foundation
import MixinClient

extension MixinClient {
    
    func appEnvironment(userID: String) async -> (App?, Bool) {
        do {
            let result = try await readChat { db in
                try (db.app(App.self, userID: userID), db.user(UserItem.self, id: userID)?.isVerified ?? false)
            }
            if result.0 != nil {
                return result
            }
            let response = try await refreshUserProfile(id: userID)
            let app = try await apps.fetch(userID: userID)
            return (app, response.isVerified)
        } catch {
            return (nil, false)
        }
    }
    
    func webApp(id: String, matching url: URL?) async throws -> App? {
        if let local = try await apps.fetch(id: id),
           url.map({ local.resourcePatterns(accepts: $0) }) ?? true
        {
            return local
        }
        let response = try await refreshUserProfile(id: id)
        guard response.app?.appID == id else {
            return nil
        }
        return try await apps.fetch(id: id)
    }
    
}
