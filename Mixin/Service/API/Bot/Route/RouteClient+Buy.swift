import Foundation
import MixinClient

extension RouteClient {
    
    struct Buy: Sendable {
        
        private let http: BotHTTPClient
        
        init(http: BotHTTPClient) {
            self.http = http
        }
        
        func profile() async throws(BotAPIError) -> RouteProfile {
            try await http.request(
                config: .route,
                method: .get,
                path: "/profile",
                timeoutInterval: nil,
            )
        }
        
        func quote(
            currency: String,
            assetID: String,
        ) async throws(BotAPIError) -> RouteQuote {
            try await http.request(
                config: .route,
                method: .post,
                path: "/quote",
                body: [
                    "currency": currency,
                    "asset_id": assetID,
                ],
                timeoutInterval: nil,
            )
        }
        
        func rampURL(
            amount: String,
            assetID: String,
            currency: String,
            destination: String,
            phoneVerifiedAt: String?,
            phone: String?,
        ) async throws(BotAPIError) -> URL {
            struct Response: Decodable {
                let url: URL
            }
            var parameters = [
                "amount": amount,
                "asset_id": assetID,
                "currency": currency,
                "destination": destination,
            ]
            if let phoneVerifiedAt {
                parameters["phone_verified_at"] = phoneVerifiedAt
            }
            if let phone {
                parameters["phone"] = phone
            }
            let response: Response = try await http.request(
                config: .route,
                method: .post,
                path: "/ramp/weburl",
                body: parameters,
                timeoutInterval: nil,
            )
            return response.url
        }
        
    }
    
}
