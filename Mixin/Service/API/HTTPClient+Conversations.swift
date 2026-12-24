import MixinClient

extension HTTPClient {
    
    enum GroupParticipantAction: Sendable {
        case remove
        case setAdmin(Bool)
    }
    
    func joinConversation(codeID: String) async throws(HTTPClientError) -> ConversationResponse {
        try await request(method: .post, path: "/conversations/\(codeID)/join")
    }
    
    func exitConversation(id: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(method: .post, path: "/conversations/\(id)/exit")
    }
    
    // The receive pipeline applies membership changes together with their system messages.
    func addGroupParticipants(
        conversationID: String,
        userIDs: [String],
    ) async throws(HTTPClientError) {
        let _: ConversationResponse = try await request(
            method: .post,
            path: "/conversations/\(conversationID)/participants/ADD",
            body: userIDs.map { ParticipantRequest(userID: $0, role: "") },
        )
    }
    
    func updateGroupParticipant(
        conversationID: String,
        userID: String,
        action: GroupParticipantAction,
    ) async throws(HTTPClientError) {
        let endpoint: String
        let role: String
        switch action {
        case .remove:
            endpoint = "REMOVE"
            role = ""
        case let .setAdmin(isAdmin):
            endpoint = "ROLE"
            role = isAdmin ? "ADMIN" : ""
        }
        let _: ConversationResponse = try await request(
            method: .post,
            path: "/conversations/\(conversationID)/participants/\(endpoint)",
            body: [ParticipantRequest(userID: userID, role: role)],
        )
    }
    
    func updateGroupName(
        conversationID: String,
        name: String,
    ) async throws(HTTPClientError) -> ConversationResponse {
        try await request(
            method: .post,
            path: "/conversations/\(conversationID)",
            body: ["conversation_id": conversationID, "name": name],
        )
    }
    
    func updateGroupAnnouncement(
        conversationID: String,
        announcement: String,
    ) async throws(HTTPClientError) -> ConversationResponse {
        try await request(
            method: .post,
            path: "/conversations/\(conversationID)",
            body: ["conversation_id": conversationID, "announcement": announcement],
        )
    }
    
    func updateGroupIcon(
        conversationID: String,
        icon: String,
    ) async throws(HTTPClientError) -> ConversationResponse {
        try await request(
            method: .post,
            path: "/conversations/\(conversationID)",
            body: ["icon_base64": icon],
        )
    }
    
    func rotateGroupInviteLink(conversationID: String) async throws(HTTPClientError) -> ConversationResponse {
        try await request(method: .post, path: "/conversations/\(conversationID)/rotate")
    }
    
    func muteConversation(
        conversationID: String,
        contactID: String?,
        duration: Int64,
    ) async throws(HTTPClientError) -> ConversationResponse {
        var body: [String: Any] = [
            "conversation_id": conversationID,
            "category": contactID == nil ? "GROUP" : "CONTACT",
            "duration": duration,
        ]
        if let contactID {
            body["participants"] = [["user_id": contactID, "role": ""]]
        }
        return try await request(method: .post, path: "/conversations/\(conversationID)/mute", body: body)
    }
    
    func updateExpiration(conversationID: String, duration: Int64) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/conversations/\(conversationID)/disappear",
            body: ["duration": duration],
        )
    }
    
}
