import MixinClient

extension HTTPClient {
    
    func authorizations(appID: String?) async throws(HTTPClientError) -> [AuthorizationResponse] {
        let path = appID.map { "/authorizations?app=\($0)" } ?? "/authorizations"
        return try await request(method: .get, path: path)
    }
    
    func revokeAuthorization(appID: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(method: .post, path: "/oauth/cancel", body: ["client_id": appID])
    }
    
    func authorizationScopes(appID: String) async throws(HTTPClientError) -> [String] {
        struct Authorization: Decodable, Sendable {
            let scopes: [String]
        }
        let authorizations: [Authorization] = try await request(method: .get, path: "/authorizations?app=\(appID)")
        return authorizations.first?.scopes ?? []
    }
    
    func declineAuthorization(codeID: String) async throws(HTTPClientError) {
        struct Code: Decodable, Sendable {
            enum CodingKeys: String, CodingKey {
                case type
                case authorizationID = "authorization_id"
            }
            
            let type: String
            let authorizationID: String?
        }
        let code: Code = try await request(method: .get, path: "/codes/\(codeID)")
        guard code.type == "authorization", let id = code.authorizationID else {
            return
        }
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/oauth/authorize",
            body: ["authorization_id": id, "scopes": [String]()] as [String: Any],
        )
    }
    
}
