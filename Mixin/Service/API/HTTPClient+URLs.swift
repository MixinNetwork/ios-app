import Foundation
import MixinClient

extension HTTPClient {
    
    func externalSchemes() async throws(HTTPClientError) -> [String] {
        try await request(method: .get, path: "/external/schemes")
    }
    
    func scheme(id: String) async throws(HTTPClientError) -> SafeScheme {
        try await request(method: .get, path: "/schemes/\(id)")
    }
    
    func code(id: String) async throws(HTTPClientError) -> QRCodeResponse {
        try await request(method: .get, path: "/codes/\(id)")
    }
    
    func authorize(_ request: AuthorizationRequest) async throws(HTTPClientError) -> AuthorizationResponse {
        try await self.request(method: .post, path: "/oauth/authorize", body: request)
    }
    
}
