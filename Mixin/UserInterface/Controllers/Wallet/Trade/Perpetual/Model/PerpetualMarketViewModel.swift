import Foundation
import MixinClient
import MixinFoundation

struct PerpetualMarketViewModel {
    
    enum PriceDisplay: Int, CaseIterable {
        case lastPrice = 0
        case markPrice = 1
    }
    
    let market: PerpetualMarket
    let iconURL: URL?
    let maxLeverageMultiplier: Decimal
    let leverage: String
    let decimalLastPrice: Decimal
    let localizedLastPrice: String
    let volume: String
    let fundingRate: String
    let change: String
    let changeColor: MarketColor
    let userDisplayPriceFormatStyle: Decimal.FormatStyle.Currency
    let description: String?
    let nextFundingAt: Date?
    let openInterest: String?
    
    init(market m: PerpetualMarket) {
        let userDisplayPriceFormatStyle = PerpetualMarket.userDisplayPriceFormatStyle(scale: m.priceScale)
        let decimalFundingRate = Decimal(string: m.fundingRate, locale: .enUSPOSIX)
        let openInterest = Decimal(string: m.openInterest, locale: .enUSPOSIX)
        let markPrice = Decimal(string: m.markPrice, locale: .enUSPOSIX)
        
        self.market = m
        self.iconURL = URL(string: m.iconURL)
        self.maxLeverageMultiplier = Decimal(m.leverage)
        self.leverage = PerpetualLeverage.stringRepresentation(multiplier: m.leverage)
        self.decimalLastPrice = m.decimalLastPrice
        self.localizedLastPrice = m.localizedLastPrice
        self.volume = m.prettyVolume
        self.fundingRate = if let decimalFundingRate {
            PercentageFormatter.string(
                from: decimalFundingRate,
                format: .precision,
                sign: .whenNegative
            )
        } else {
            m.fundingRate
        }
        self.change = m.changePercentage
        self.changeColor = m.decimalChange >= 0 ? .rising : .falling
        self.userDisplayPriceFormatStyle = userDisplayPriceFormatStyle
        if let description = m.descriptions?[Market.languageIdentifier],
           !description.isEmpty
        {
            self.description = description
        } else {
            self.description = nil
        }
        self.nextFundingAt = Date(rfc3339: m.nextFundingAt)
        if let openInterest, let markPrice {
            let value = openInterest * markPrice
            if value == 0 {
                self.openInterest = nil
            } else {
                self.openInterest = NamedLargeNumberFormatter.string(number: value, currency: .usd)
            }
        } else {
            self.openInterest = nil
        }
    }
    
}
