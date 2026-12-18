import UIKit
import MixinServices

enum CandlePriceFormatMode {
    /// Decimal formatting with grouping separator, fixed zero-padded decimals, HALF_UP rounding, and no currency symbol.
    case decimal(priceScale: Int?)
    /// Existing currency style (e.g., PerpetualMarket.userDisplayPriceFormatStyle(scale:)).
    case currencyStyle(Decimal.FormatStyle.Currency)
    /// Custom formatting closure receiving (value, derivedDecimals).
    case custom((Decimal, Int) -> String)
}

struct CandleChartLabels: Equatable {
    
    let open: String
    let close: String
    let high: String
    let low: String
    let date: String
    
    static let `default` = CandleChartLabels(
        open: "Open",
        close: "Close",
        high: "High",
        low: "Low",
        date: "Date"
    )
    
    static var localized: CandleChartLabels {
        CandleChartLabels(
            open: R.string.localizable.kline_open(),
            close: R.string.localizable.kline_close(),
            high: R.string.localizable.kline_high(),
            low: R.string.localizable.kline_low(),
            date: R.string.localizable.date()
        )
    }
    
    init(open: String, close: String, high: String, low: String, date: String) {
        self.open = open
        self.close = close
        self.high = high
        self.low = low
        self.date = date
    }
    
}

enum CandlePriceFormatter {
    
    static let minimumAxisWidth: CGFloat = 48
    static let axisHorizontalPadding: CGFloat = 16
    
    static func nicePriceStep(span: Double, targetLines: Int) -> Double {
        guard span.isFinite, span > 0 else { return 1 }
        let rawStep = span / Double(max(1, targetLines))
        let magnitude = pow(10, floor(log10(rawStep)))
        let normalized = rawStep / magnitude
        let multiplier: Double = switch normalized {
        case ...1.25: 1
        case ...2.25: 2
        case ...3.5: 2.5
        case ...7: 5
        default: 10
        }
        return multiplier * magnitude
    }
    
    static func nicePriceTicks(minPrice: Double, maxPrice: Double, step: Double) -> [Double] {
        guard step.isFinite, step > 0, maxPrice > minPrice,
              let first = Int64(exactly: ceil(minPrice / step)),
              let last = Int64(exactly: floor(maxPrice / step)), first <= last
        else { return [] }
        let (distance, overflow) = last.subtractingReportingOverflow(first)
        guard !overflow, distance <= 20 else { return [] }
        return (first...last).map { Double($0) * step }
    }
    
    static func isMultipleOfStep(_ value: Double, step: Double) -> Bool {
        guard step > 0 else { return false }
        let quotient = value / step
        return abs(quotient - quotient.rounded()) < 1e-4
    }
    
    static func priceDecimals(candles: [PerpetualCandleViewModel], priceScale: Int?) -> Int {
        if let priceScale {
            return max(0, min(18, priceScale))
        }
        guard !candles.isEmpty else {
            return 2
        }
        var maxFractionDigits = 0
        for candle in candles {
            let plain = candle.close.decimalValue.formatted(
                Decimal.FormatStyle.number
                    .locale(.enUSPOSIX)
                    .grouping(.never)
                    .sign(strategy: .never)
                    .precision(.fractionLength(0...18))
            )
            guard let dotIndex = plain.firstIndex(of: ".") else {
                continue
            }
            var fractional = plain[plain.index(after: dotIndex)...]
            while fractional.last == "0" {
                fractional = fractional.dropLast()
            }
            if fractional.count > maxFractionDigits {
                maxFractionDigits = fractional.count
            }
        }
        return max(0, min(10, maxFractionDigits))
    }
    
    static func format(
        _ value: Decimal,
        mode: CandlePriceFormatMode,
        candles: [PerpetualCandleViewModel],
        locale: Locale
    ) -> String {
        switch mode {
        case .decimal(let priceScale):
            let decimals = priceDecimals(candles: candles, priceScale: priceScale)
            return formatDecimal(value, decimals: decimals, locale: locale)
        case .currencyStyle(let style):
            return value.formatted(style)
        case .custom(let formatter):
            let decimals = priceDecimals(candles: candles, priceScale: nil)
            return formatter(value, decimals)
        }
    }
    
    static func formatDecimal(
        _ value: Decimal,
        decimals: Int,
        locale: Locale
    ) -> String {
        let clampedDecimals = max(0, min(18, decimals))
        let style = Decimal.FormatStyle.number
            .locale(locale)
            .grouping(.automatic)
            .precision(.fractionLength(clampedDecimals))
            .rounded(rule: .toNearestOrAwayFromZero)
        return value.formatted(style)
    }
    
    static func formatChangePercentage(
        open: Decimal,
        close: Decimal,
        locale: Locale
    ) -> String {
        let isRising = close >= open
        let prefix = isRising ? "↑" : "↓"
        guard open != 0 else {
            let zero = Decimal(0).formatted(
                Decimal.FormatStyle.number
                    .locale(locale)
                    .grouping(.never)
                    .precision(.fractionLength(2))
            )
            return "\(prefix)\(zero)%"
        }
        let change = abs((close - open) / open * 100)
        let formatted = change.formatted(
            Decimal.FormatStyle.number
                .locale(locale)
                .grouping(.never)
                .precision(.fractionLength(2))
                .rounded(rule: .toNearestOrAwayFromZero)
        )
        return "\(prefix)\(formatted)%"
    }
    
    static func measureAxisWidth(
        candles: [PerpetualCandleViewModel],
        latestPrice: Decimal?,
        mode: CandlePriceFormatMode,
        font: UIFont,
        locale: Locale
    ) -> CGFloat {
        var candidates: [Decimal] = []
        if !candles.isEmpty {
            var globalHigh = candles[0].high.decimalValue
            var globalLow = candles[0].low.decimalValue
            for candle in candles {
                let high = candle.high.decimalValue
                let low = candle.low.decimalValue
                if high > globalHigh {
                    globalHigh = high
                }
                if low < globalLow {
                    globalLow = low
                }
            }
            candidates.append(globalHigh)
            candidates.append(globalLow)
        }
        if let latestPrice, !latestPrice.isNaN {
            candidates.append(latestPrice)
        }
        guard !candidates.isEmpty else {
            return minimumAxisWidth
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        var widest: CGFloat = 0
        for candidate in candidates {
            let text = format(candidate, mode: mode, candles: candles, locale: locale)
            let width = (text as NSString).size(withAttributes: attributes).width
            if width > widest {
                widest = width
            }
        }
        return max(ceil(widest) + axisHorizontalPadding, minimumAxisWidth)
    }
    
}
