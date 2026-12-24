import Foundation

extension HTTPClient {
    
    public func acknowledgements(
        _ acknowledgements: [AckMessageRequest],
    ) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/acknowledgements",
            body: acknowledgements,
            options: .default,
        )
    }
    
    public func messageStatuses(
        offset: Int64,
    ) async throws(HTTPClientError) -> [BlazeMessageData] {
        try await request(
            method: .get,
            path: "/messages/status/\(offset)",
            body: nil,
            options: .default,
        )
    }
    
    public func conversations(
        id conversationID: String,
    ) async throws(HTTPClientError) -> ConversationResponse {
        try await request(
            method: .get,
            path: "/conversations/\(conversationID)",
            body: nil,
            options: .default,
        )
    }
    
    public func conversations(
        _ payload: CreateConversationRequest,
    ) async throws(HTTPClientError) -> ConversationResponse {
        try await request(
            method: .post,
            path: "/conversations",
            body: payload,
            options: .default,
        )
    }
    
    public func users(
        id userID: String,
    ) async throws(HTTPClientError) -> UserResponse {
        try await request(
            method: .get,
            path: "/users/\(userID)",
            body: nil,
            options: .default,
        )
    }
    
    public func fetchUsers(
        ids userIDs: [String],
    ) async throws(HTTPClientError) -> [UserResponse] {
        let responses: [UserResponse] = try await request(
            method: .post,
            path: "/users/fetch",
            body: userIDs,
            options: .default,
        )
        // `is_deactivated` returned by `/users/fetch` is not authoritative.
        return responses.map { response in
            UserResponse(
                userID: response.userID,
                fullName: response.fullName,
                biography: response.biography,
                relationship: response.relationship,
                identityNumber: response.identityNumber,
                avatarURL: response.avatarURL,
                phone: response.phone,
                isVerified: response.isVerified,
                muteUntil: response.muteUntil,
                createdAt: response.createdAt,
                app: response.app,
                isScam: response.isScam,
                isDeactivated: nil,
                membership: response.membership,
            )
        }
    }
    
    public func fetchSessions(
        userIDs: [String],
    ) async throws(HTTPClientError) -> [UserSessionResponse] {
        try await request(
            method: .post,
            path: "/sessions/fetch",
            body: userIDs,
            options: .default,
        )
    }
    
    public func signalKeyCount() async throws(HTTPClientError) -> SignalKeyCountResponse {
        try await request(
            method: .get,
            path: "/signal/keys/count",
            body: nil,
            options: .default,
        )
    }
    
    public func signalKeys(
        _ payload: SignalKeyUploadRequest,
    ) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/signal/keys",
            body: payload,
            options: .default,
        )
    }
    
    public func circles(
        id circleID: String,
    ) async throws(HTTPClientError) -> CircleResponse {
        try await request(
            method: .get,
            path: "/circles/\(circleID)",
            body: nil,
            options: .default,
        )
    }
    
    public func stickers(
        id stickerID: String,
    ) async throws(HTTPClientError) -> StickerResponse {
        try await request(
            method: .get,
            path: "/stickers/\(stickerID)",
            body: nil,
            options: .default,
        )
    }
    
    public func safeAssets(
        id assetID: String,
    ) async throws(HTTPClientError) -> SafeAssetResponse {
        try await request(
            method: .get,
            path: "/safe/assets/\(assetID)",
            body: nil,
            options: .default,
        )
    }
    
    public func legacyAsset<Response: Decodable & Sendable>(
        id: String,
    ) async throws(HTTPClientError) -> Response {
        try await request(method: .get, path: "/assets/\(id)")
    }
    
    public func networkChains(
        id chainID: String,
    ) async throws(HTTPClientError) -> ChainResponse {
        try await request(
            method: .get,
            path: "/network/chains/\(chainID)",
            body: nil,
            options: .default,
        )
    }
    
    public func safeInscriptionItems(
        hash inscriptionHash: String,
    ) async throws(HTTPClientError) -> InscriptionResponse {
        try await request(
            method: .get,
            path: "/safe/inscriptions/items/\(inscriptionHash)",
            body: nil,
            options: .default,
        )
    }
    
    public func safeInscriptionCollections(
        hash collectionHash: String,
    ) async throws(HTTPClientError) -> InscriptionCollectionResponse {
        try await request(
            method: .get,
            path: "/safe/inscriptions/collections/\(collectionHash)",
            body: nil,
            options: .default,
        )
    }
    
    public func attachments() async throws(HTTPClientError) -> AttachmentResponse {
        try await request(
            method: .post,
            path: "/attachments",
            body: nil,
            options: .default,
        )
    }
    
    public func attachments(
        id attachmentID: String,
    ) async throws(HTTPClientError) -> AttachmentResponse {
        try await request(
            method: .get,
            path: "/attachments/\(attachmentID)",
            body: nil,
            options: .default,
        )
    }
    
    public func turnServers() async throws(HTTPClientError) -> [TURNServerResponse] {
        try await request(
            method: .get,
            path: "/turn",
            body: nil,
            options: .default,
        )
    }
    
}
