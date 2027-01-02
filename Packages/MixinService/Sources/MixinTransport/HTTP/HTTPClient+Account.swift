import Foundation
import MixinAuth

extension HTTPClient {
    
    public func safeMe() async throws(HTTPClientError) -> Account {
        try await request(method: .get, path: "/safe/me")
    }
    
    public func provisioningCode() async throws(HTTPClientError) -> String {
        struct Response: Decodable {
            let code: String
        }
        let response: Response = try await request(method: .get, path: "/device/provisioning/code")
        return response.code
    }
    
}
