import MixinClient

extension HTTPClient {
    
    struct FavoriteApp: Decodable, Sendable {
        
        enum CodingKeys: String, CodingKey {
            case appID = "app_id"
            case createdAt = "created_at"
        }
        
        let appID: String
        let createdAt: String?
        
    }
    
    enum RelationshipAction: String, Sendable {
        case add = "ADD"
        case remove = "REMOVE"
        case update = "UPDATE"
        case block = "BLOCK"
        case unblock = "UNBLOCK"
        case report = "REPORT"
    }
    
    func friends() async throws(HTTPClientError) -> [UserResponse] {
        try await request(method: .get, path: "/friends")
    }
    
    func addContact(userID: String) async throws(HTTPClientError) -> UserResponse {
        try await request(
            method: .post,
            path: "/relationships",
            body: ["user_id": userID, "action": "ADD"],
        )
    }
    
    func changeRelationship(
        userID: String,
        fullName: String?,
        action: RelationshipAction,
    ) async throws(HTTPClientError) -> UserResponse {
        var payload = ["user_id": userID, "action": action == .report ? "BLOCK" : action.rawValue]
        payload["full_name"] = fullName
        return try await request(
            method: .post,
            path: action == .report ? "/reports" : "/relationships",
            body: payload,
        )
    }
    
    func blockingUsers() async throws(HTTPClientError) -> [UserResponse] {
        try await request(method: .get, path: "/blocking_users")
    }
    
    func searchUser(keyword: String) async throws(HTTPClientError) -> UserResponse {
        try await request(method: .get, path: "/search/\(keyword)")
    }
    
    func favoriteApps(userID: String) async throws(HTTPClientError) -> [FavoriteApp] {
        try await request(method: .get, path: "/users/\(userID)/apps/favorite")
    }
    
    func uploadContacts(_ contacts: [PhoneContact]) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/contacts",
            body: contacts.map { ["full_name": $0.fullName, "phone": $0.phoneNumber] },
        )
    }
    
    func favoriteApp(id: String) async throws(HTTPClientError) -> FavoriteApp {
        try await request(method: .post, path: "/apps/\(id)/favorite")
    }
    
    func unfavoriteApp(id: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(method: .post, path: "/apps/\(id)/unfavorite")
    }
    
}
