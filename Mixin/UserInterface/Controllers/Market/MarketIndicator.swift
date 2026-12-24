import UIKit
import MixinClient

final class MarketIndicator {
    
    struct Sentiment {
        
        enum Level {
            case extremeFear
            case fear
            case neutral
            case greed
            case extremeGreed
        }
        
        let value: Int
        let level: Level
        let title: String
        let color: UIColor
        
        init?(rawValue: String) {
            let value: Int
            if let intValue = Int(rawValue) {
                value = min(max(intValue, 0), 100)
            } else {
                return nil
            }
            self.value = value
            switch value {
            case 0...30:
                self.level = .extremeFear
                self.title = R.string.localizable.sentiment_extreme_fear()
                self.color = UIColor(displayP3RgbValue: 0xDB4444)
            case 31...45:
                self.level = .fear
                self.title = R.string.localizable.sentiment_fear()
                self.color = UIColor(displayP3RgbValue: 0xE88D02)
            case 46...55:
                self.level = .neutral
                self.title = R.string.localizable.sentiment_neutral()
                self.color = UIColor(displayP3RgbValue: 0xEEBA00)
            case 56...70:
                self.level = .greed
                self.title = R.string.localizable.sentiment_greed()
                self.color = UIColor(displayP3RgbValue: 0x8ACC00)
            default:
                self.level = .extremeGreed
                self.title = R.string.localizable.sentiment_extreme_greed()
                self.color = UIColor(displayP3RgbValue: 0x15C983)
            }
        }
        
    }
    
    let sentiment: Sentiment?
    let marketCap: String
    let marketCapChange: String
    let marketCapColor: MarketColor
    let volume: String
    let volumeChange: String
    let volumeColor: MarketColor
    let btcPercentage: Double
    let btcPercentageString: String
    let otherPercentageString: String
    
    init(market: GlobalMarket, currency: FiatCurrency) {
        self.sentiment = Sentiment(rawValue: market.fearAndGreedIndex)
        self.marketCap = NamedLargeNumberFormatter.string(
            number: market.marketCap * currency.decimalRate,
            currency: currency,
        )
        self.marketCapChange = NumberFormatter.percentage.string(
            decimal: market.marketCapChangePercentage / 100
        ) ?? "-"
        self.marketCapColor = .byValue(market.marketCapChangePercentage)
        
        self.volume = NamedLargeNumberFormatter.string(
            number: market.volume * currency.decimalRate,
            currency: currency,
        )
        self.volumeChange = NumberFormatter.percentage.string(
            decimal: market.volumeChangePercentage / 100
        ) ?? "-"
        self.volumeColor = .byValue(market.volumeChangePercentage)
        
        let btcPercentage = withUnsafePointer(to: market.dominancePercentage / 100) { percentage in
            var result = Decimal()
            NSDecimalRound(&result, percentage, 4, .plain)
            return result
        }
        self.btcPercentage = NSDecimalNumber(decimal: btcPercentage).doubleValue
        self.btcPercentageString = NumberFormatter.percentage.string(decimal: btcPercentage) ?? "-"
        
        let otherPercentage = 1 - btcPercentage
        self.otherPercentageString = NumberFormatter.percentage.string(decimal: otherPercentage) ?? "-"
    }
    
}

extension MarketIndicator: Equatable {
    
    static func == (lhs: MarketIndicator, rhs: MarketIndicator) -> Bool {
        lhs === rhs
    }
    
}

extension MarketIndicator: Hashable {
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
    
}
