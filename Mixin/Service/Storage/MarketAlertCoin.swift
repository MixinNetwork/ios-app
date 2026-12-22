import Foundation
import MixinFoundation
import GRDB

class MarketAlertCoin: Decodable, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case coinID = "coin_id"
        case name
        case symbol = "symbol"
        case iconURL = "icon_url"
        case currentPrice = "current_price"
    }
    
    let coinID: String
    let name: String
    let symbol: String
    let iconURL: String
    let currentPrice: String
    
    private(set) lazy var decimalPrice = Decimal(string: currentPrice, locale: .enUSPOSIX) ?? 0
    private(set) lazy var localizedUSDPrice = CurrencyFormatter.localizedString(
        from: decimalPrice,
        format: .fiatMoneyPrice,
        sign: .never,
        symbol: .custom("USD")
    )
    
    init(coinID: String, name: String, symbol: String, iconURL: String, currentPrice: String) {
        self.coinID = coinID
        self.name = name
        self.symbol = symbol
        self.iconURL = iconURL
        self.currentPrice = currentPrice
    }
    
    convenience init(market: Market) {
        self.init(
            coinID: market.coinID,
            name: market.name,
            symbol: market.symbol,
            iconURL: market.iconURL,
            currentPrice: market.currentPrice
        )
    }
    
}
