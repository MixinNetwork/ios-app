import Foundation
import MixinClient
import MixinFoundation

struct EarnAccount {
    
    let usdBalance: Decimal
    let availableAssetIDs: Set<String>
    let iconURLs: [URL]
    let maxAPY: String?
    
    init(client: MixinClient, products: [EarnProduct]) async throws {
        let tokens = try await client.tokens(with: products.map(\.assetID))
        let prices = Dictionary(uniqueKeysWithValues: tokens.map { ($0.assetID, $0.decimalUSDPrice) })
        var usdBalance: Decimal = 0
        var assetIDs: Set<String> = []
        var urls: [URL] = []
        var maxAPY: Decimal?
        for product in products {
            if let price = prices[product.assetID] {
                var balance: Decimal = 0
                if let principal = Decimal(string: product.account.totalPrincipal, locale: .enUSPOSIX) {
                    balance += principal
                }
                if let earnings = Decimal(string: product.account.redeemableEarnings, locale: .enUSPOSIX) {
                    balance += earnings
                }
                usdBalance += balance * price
            }
            assetIDs.insert(product.assetID)
            if let url = URL(string: product.iconURL), !urls.contains(url) {
                urls.append(url)
            }
            let rates = product.annualRates.compactMap { rate in
                Decimal(string: rate, locale: .enUSPOSIX)
            }.filter { rate in
                rate > 0
            }
            if let productMaxAPY = rates.max() {
                if let currentMaxAPY = maxAPY {
                    maxAPY = max(currentMaxAPY, productMaxAPY)
                } else {
                    maxAPY = productMaxAPY
                }
            }
        }
        self.usdBalance = usdBalance
        self.availableAssetIDs = assetIDs
        self.iconURLs = urls
        self.maxAPY = if let maxAPY {
            PercentageFormatter.string(
                from: maxAPY,
                format: .pretty,
                sign: .never,
                options: .keepOneFractionDigitForZero,
            )
        } else {
            nil
        }
    }
    
}
