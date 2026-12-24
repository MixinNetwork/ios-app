import Foundation
import MixinClient

struct EarnClient: Sendable {
    
    private let http: BotHTTPClient
    
    init(http: BotHTTPClient) {
        self.http = http
    }
    
    func products() async throws(BotAPIError) -> [EarnProduct] {
        try await http.request(
            config: .earn,
            method: .get,
            path: "/productions",
            timeoutInterval: nil,
        )
    }
    
}
