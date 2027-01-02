import Foundation
import MixinClient
import MixinFoundation

struct ReloadGlobalMarketTask: WalletTask {
    
    @MainActor private static var lastReloadingDate: Date = .distantPast
    
    let key = "reload-global-market"
    
    private let refreshInterval: TimeInterval = 5 * .minute
    
    func run(in session: SignedInSession) async throws {
        let nextReloadingDate = await MainActor.run {
            Self.lastReloadingDate.addingTimeInterval(refreshInterval)
        }
        guard nextReloadingDate.timeIntervalSinceNow <= 0 else {
            session.client.logs.general.debug(
                category: "ReloadGlobalMarketTask",
                message: "Not reloading before \(nextReloadingDate)",
            )
            return
        }
        let market = try await session.route.markets.global()
        try Task.checkCancellation()
        try await session.client.setGlobalMarket(market)
        await MainActor.run {
            Self.lastReloadingDate = Date()
        }
        session.client.logs.general.debug(
            category: "ReloadGlobalMarketTask",
            message: "Updated",
        )
    }
    
}
