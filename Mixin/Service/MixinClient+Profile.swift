import MixinClient

extension MixinClient {
    
    /// Returns the saved user. Loads it from the server only if it's missing.
    func localOrRemoteUser(id: String) async throws -> UserItem {
        if let user = try await users.fetchItem(id: id) {
            return user
        }
        try await refreshUserProfile(id: id)
        guard let user = try await users.fetchItem(id: id) else {
            throw HTTPClient.HTTPClientError.response(.notFound)
        }
        return user
    }
    
    func changeRelationship(
        id: String,
        fullName: String?,
        action: HTTPClient.RelationshipAction,
    ) async throws -> UserItem? {
        let response = try await http.changeRelationship(userID: id, fullName: fullName, action: action)
        try Task.checkCancellation()
        try await users.upsertProfiles([response])
        return try await users.fetchItem(id: id)
    }
    
    /// Always loads the user from the server.
    @discardableResult
    func refreshUserProfile(id: String) async throws -> UserResponse {
        let response = try await http.users(id: id)
        try Task.checkCancellation()
        try await users.upsertProfiles([response])
        return response
    }
    
}
