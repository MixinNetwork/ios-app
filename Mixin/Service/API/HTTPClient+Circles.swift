import MixinClient

extension HTTPClient {
    
    func circles() async throws(HTTPClientError) -> [CircleResponse] {
        try await request(
            method: .get,
            path: "/circles",
            body: nil,
            options: .default,
        )
    }
    
    func circleConversations(
        circleID: String,
        offset: String?,
        limit: Int,
    ) async throws(HTTPClientError) -> [CircleConversationResponse] {
        var path = "/circles/\(circleID)/conversations?limit=\(limit)"
        if let offset {
            path += "&offset=\(offset)"
        }
        return try await request(
            method: .get,
            path: path,
            body: nil,
            options: .default,
        )
    }
    
    func createCircle(name: String) async throws(HTTPClientError) -> CircleResponse {
        try await request(method: .post, path: "/circles", body: ["name": name])
    }
    
    func renameCircle(id: String, name: String) async throws(HTTPClientError) -> CircleResponse {
        try await request(method: .post, path: "/circles/\(id)", body: ["name": name])
    }
    
    func deleteCircle(id: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(method: .post, path: "/circles/\(id)/delete")
    }
    
    func updateCircleConversations(
        id: String,
        changes: [(conversationID: String, userID: String?, adding: Bool)],
    ) async throws(HTTPClientError) -> [CircleConversationResponse] {
        let body = changes.map { change in
            var entry = ["conversation_id": change.conversationID, "action": change.adding ? "ADD" : "REMOVE"]
            entry["user_id"] = change.userID
            return entry
        }
        return try await request(method: .post, path: "/circles/\(id)/conversations", body: body)
    }
    
    func updateCircleMembership(
        circleID: String,
        conversationID: String,
        userID: String?,
        adding: Bool,
    ) async throws(HTTPClientError) -> [CircleConversationResponse] {
        let path = userID.map { "/users/\($0)/circles" } ?? "/conversations/\(conversationID)/circles"
        return try await request(
            method: .post,
            path: path,
            body: [["circle_id": circleID, "action": adding ? "ADD" : "REMOVE"]],
        )
    }
    
}
