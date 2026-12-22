import Foundation
import MixinFoundation

struct TickerResponse: Codable {
    
    let priceUsd: String
    
    private(set) lazy var decimalUSDPrice = Decimal(string: priceUsd, locale: .enUSPOSIX) ?? 0
    
    enum CodingKeys: String, CodingKey {
        case priceUsd = "price_usd"
    }
    
}
