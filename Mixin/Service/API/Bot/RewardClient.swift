import Foundation
import MixinClient

struct RewardClient: Sendable {
    
    private let http: BotHTTPClient
    
    init(http: BotHTTPClient) {
        self.http = http
    }
    
    func referral() async throws(BotAPIError) -> Referral {
        try await http.request(
            config: .rewards,
            method: .get,
            path: "/referral",
            timeoutInterval: nil,
        )
    }
    
    func appBanners() async throws(BotAPIError) -> [AppBanner] {
        try await http.request(
            config: .rewards,
            method: .get,
            path: "/app-banners",
            timeoutInterval: nil,
        )
    }
    
}
