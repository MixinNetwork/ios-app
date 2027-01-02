import Foundation
import MixinFoundation
import MixinClient

struct MarketStatistics {
    
    let high24H: String?
    let low24H: String?
    let marketCap: String?
    let fiatMoneyVolume24H: String?
    
    init(market: Market, currency: FiatCurrency) {
        let high24H: String?
        if let value = Decimal(string: market.high24H, locale: .enUSPOSIX) {
            high24H = CurrencyFormatter.localizedString(
                from: value * currency.decimalRate,
                format: .fiatMoneyPrice,
                sign: .never,
                symbol: .currencySymbol(currency)
            )
        } else {
            high24H = nil
        }
        let low24H: String?
        if let value = Decimal(string: market.low24H, locale: .enUSPOSIX) {
            low24H = CurrencyFormatter.localizedString(
                from: value * currency.decimalRate,
                format: .fiatMoneyPrice,
                sign: .never,
                symbol: .currencySymbol(currency)
            )
        } else {
            low24H = nil
        }
        let marketCap: String?
        if let value = Decimal(string: market.marketCap, locale: .enUSPOSIX), !value.isZero {
            marketCap = NamedLargeNumberFormatter.string(
                number: value * currency.decimalRate,
                currency: currency,
            )
        } else {
            marketCap = .notApplicable
        }
        let fiatMoneyVolume24H = NamedLargeNumberFormatter.string(
            number: market.decimalVolume * currency.decimalRate,
            currency: currency,
        )
        
        self.high24H = high24H
        self.low24H = low24H
        self.marketCap = marketCap
        self.fiatMoneyVolume24H = fiatMoneyVolume24H
    }
    
}
