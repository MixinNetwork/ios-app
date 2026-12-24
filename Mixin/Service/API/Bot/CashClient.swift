import Foundation
import MixinClient

struct CashClient: Sendable {
    
    private let http: BotHTTPClient
    
    init(http: BotHTTPClient) {
        self.http = http
    }
    
    func account() async throws(BotAPIError) -> CashAccount {
        try await http.request(
            config: .cash,
            method: .get,
            path: "/account",
            timeoutInterval: nil,
        )
    }
    
}
