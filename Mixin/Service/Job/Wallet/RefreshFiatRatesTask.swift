import Foundation
import MixinClient

struct RefreshFiatRatesTask: WalletTask {
    
    let key = "refresh-fiat-rates"
    
    func run(in session: SignedInSession) async throws {
        let client = session.client
        let rates = try await client.http.fiatRates()
        try Task.checkCancellation()
        client.userDefaults.global.modify(.currencyRates) { cached in
            cached.merge(rates) { _, latest in latest }
        }
    }
    
}
