import Foundation
import MixinClient

final class RouteClient: Sendable {
    
    let spot: Spot
    let perps: Perps
    let markets: Markets
    let web3: Web3
    let rpc: RPC
    let buy: Buy
    
    init(
        http: BotHTTPClient,
        logger: MixinLogger,
    ) {
        self.spot = Spot(http: http, logger: logger)
        self.perps = Perps(http: http, logger: logger)
        self.markets = Markets(http: http)
        self.web3 = Web3(http: http)
        self.rpc = RPC(http: http, logger: logger)
        self.buy = Buy(http: http)
    }
    
}
