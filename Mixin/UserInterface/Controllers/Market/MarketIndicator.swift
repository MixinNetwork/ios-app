import UIKit
import MixinServices

final class MarketIndicator {
    
    struct Sentiment {
        
        enum Level {
            
            case extremeFear
            case fear
            case neutral
            case greed
            case extremeGreed
            
            var title: String {
                switch self {
                case .extremeFear:
                    R.string.localizable.sentiment_extreme_fear()
                case .fear:
                    R.string.localizable.sentiment_fear()
                case .neutral:
                    R.string.localizable.sentiment_neutral()
                case .greed:
                    R.string.localizable.sentiment_greed()
                case .extremeGreed:
                    R.string.localizable.sentiment_extreme_greed()
                }
            }
            
            var color: UIColor {
                switch self {
                case .extremeFear:
                    UIColor(displayP3RgbValue: 0xDB4444)
                case .fear:
                    UIColor(displayP3RgbValue: 0xE88D02)
                case .neutral:
                    UIColor(displayP3RgbValue: 0xEEBA00)
                case .greed:
                    UIColor(displayP3RgbValue: 0x8ACC00)
                case .extremeGreed:
                    UIColor(displayP3RgbValue: 0x15C983)
                }
            }
            
        }
        
        let value: Int
        let level: Level
        
        init?(rawValue: String?) {
            guard let trimmed = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            let parsed: Int
            if let intValue = Int(trimmed) {
                parsed = intValue
            } else if let doubleValue = Double(trimmed), doubleValue.isFinite {
                parsed = Int(doubleValue.rounded())
            } else {
                return nil
            }
            let clamped = min(max(parsed, 0), 100)
            self.value = clamped
            self.level = switch clamped {
            case 0...30:
                .extremeFear
            case 31...45:
                .fear
            case 46...55:
                .neutral
            case 56...70:
                .greed
            default:
                .extremeGreed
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
    
    init(market: GlobalMarket) {
        self.sentiment = Sentiment(rawValue: market.fearAndGreedIndex)
        self.marketCap = NamedLargeNumberFormatter.string(
            number: market.marketCap * Currency.current.decimalRate,
            currency: .current,
        )
        self.marketCapChange = NumberFormatter.percentage.string(
            decimal: market.marketCapChangePercentage / 100
        ) ?? "-"
        self.marketCapColor = .byValue(market.marketCapChangePercentage)
        
        self.volume = NamedLargeNumberFormatter.string(
            number: market.volume * Currency.current.decimalRate,
            currency: .current,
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
