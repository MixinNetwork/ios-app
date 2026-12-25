import Foundation

public enum BalanceHistoryRange: String, CaseIterable, Hashable {
    
    case day = "1D"
    case week = "1W"
    case month = "1M"
    case year = "1Y"
    case all = "ALL"
    
    public var granularity: Int {
        switch self {
        case .day:
            AssetPriceHistory.Granularity.hourly.rawValue
        case .week:
            AssetPriceHistory.Granularity.hour6.rawValue
        case .month:
            AssetPriceHistory.Granularity.daily.rawValue
        case .year:
            AssetPriceHistory.Granularity.weekly.rawValue
        case .all:
            AssetPriceHistory.Granularity.all.rawValue
        }
    }
    
}

public enum BalanceChartMode: Int, CaseIterable, Hashable {
    case value
    case pnl
}

public enum WalletAssetCategory: Int, CaseIterable, Hashable {
    case assets
    case collectibles
}

public struct WalletAssetCategorySummary: Equatable {
    
    public let category: WalletAssetCategory
    public let valueUSD: Decimal
    public let percentage: Decimal
    
    public init(
        category: WalletAssetCategory,
        valueUSD: Decimal,
        percentage: Decimal,
    ) {
        self.category = category
        self.valueUSD = valueUSD
        self.percentage = percentage
    }
    
}

public struct WalletAssetHolding: Equatable {
    
    public let assetID: String
    public let amount: Decimal
    public let priceUSD: Decimal
    public let changeRatio: Decimal?
    
    public init(
        assetID: String,
        amount: Decimal,
        priceUSD: Decimal,
        changeRatio: Decimal?,
    ) {
        self.assetID = assetID
        self.amount = amount
        self.priceUSD = priceUSD
        self.changeRatio = changeRatio
    }
    
}

public struct HourlyDeltaPoint: Equatable {
    
    public let bucketHour: Int64
    public let deltaAmount: Decimal
    
    public init(bucketHour: Int64, deltaAmount: Decimal) {
        self.bucketHour = bucketHour
        self.deltaAmount = deltaAmount
    }
    
}

public struct AssetBalanceSeries: Equatable {
    
    public let assetID: String
    public let liveAmount: Decimal
    public let livePriceUSD: Decimal
    public let sortedDeltas: [HourlyDeltaPoint]
    
    public init(
        assetID: String,
        liveAmount: Decimal,
        livePriceUSD: Decimal,
        sortedDeltas: [HourlyDeltaPoint],
    ) {
        self.assetID = assetID
        self.liveAmount = liveAmount
        self.livePriceUSD = livePriceUSD
        self.sortedDeltas = sortedDeltas
    }
    
}

public struct BalanceHistoryPoint: Equatable {
    
    public let timestampMilliseconds: Int64
    public let valueUSD: Decimal
    
    public init(timestampMilliseconds: Int64, valueUSD: Decimal) {
        self.timestampMilliseconds = timestampMilliseconds
        self.valueUSD = valueUSD
    }
    
}

public struct WalletBalanceChange: Equatable {
    
    public let changeUSD: Decimal
    public let percentage: Decimal
    
    public init(changeUSD: Decimal, percentage: Decimal) {
        self.changeUSD = changeUSD
        self.percentage = percentage
    }
    
}

public struct BalancePnLPoint: Equatable {
    
    public let timestampMilliseconds: Int64
    public let startCumulativePnLUSD: Decimal
    public let cumulativePnLUSD: Decimal
    public let intervalPnLUSD: Decimal
    public let cumulativeCostBasisUSD: Decimal
    
    public var cumulativeChange: WalletBalanceChange {
        if cumulativeCostBasisUSD > 0 {
            let percentage = WalletBalanceCalculator.rounded(
                cumulativePnLUSD * 100 / cumulativeCostBasisUSD,
                scale: 2,
                mode: .plain,
            )
            return WalletBalanceChange(changeUSD: cumulativePnLUSD, percentage: percentage)
        } else {
            return WalletBalanceChange(changeUSD: cumulativePnLUSD, percentage: 0)
        }
    }
    
    public init(
        timestampMilliseconds: Int64,
        startCumulativePnLUSD: Decimal,
        cumulativePnLUSD: Decimal,
        intervalPnLUSD: Decimal,
        cumulativeCostBasisUSD: Decimal,
    ) {
        self.timestampMilliseconds = timestampMilliseconds
        self.startCumulativePnLUSD = startCumulativePnLUSD
        self.cumulativePnLUSD = cumulativePnLUSD
        self.intervalPnLUSD = intervalPnLUSD
        self.cumulativeCostBasisUSD = cumulativeCostBasisUSD
    }
    
}

public struct BalanceHistorySeries: Equatable {
    
    public struct MissingPriceSummary: Equatable {
        
        public let missingAtTimestampUSD: Decimal
        public let excludedEndValueUSD: Decimal
        
        public init(
            missingAtTimestampUSD: Decimal,
            excludedEndValueUSD: Decimal,
        ) {
            self.missingAtTimestampUSD = missingAtTimestampUSD
            self.excludedEndValueUSD = excludedEndValueUSD
        }
        
    }
    
    public let valuePoints: [BalanceHistoryPoint]
    public let pnlPoints: [BalancePnLPoint]
    public let leadInValueUSD: Decimal?
    public let missingPricesByTimestamp: [Int64: MissingPriceSummary]
    
    public init(
        valuePoints: [BalanceHistoryPoint],
        pnlPoints: [BalancePnLPoint],
        leadInValueUSD: Decimal?,
        missingPricesByTimestamp: [Int64: MissingPriceSummary],
    ) {
        self.valuePoints = valuePoints
        self.pnlPoints = pnlPoints
        self.leadInValueUSD = leadInValueUSD
        self.missingPricesByTimestamp = missingPricesByTimestamp
    }
    
}

public struct WaterfallChartYAxis: Equatable {
    
    public let minValue: Double
    public let maxValue: Double
    public let zeroFractionFromTop: Double
    
    public static func make(from points: [BalancePnLPoint], fiatRate: Double) -> WaterfallChartYAxis {
        var rawMin = 0.0
        var rawMax = 0.0
        for point in points {
            let start = (point.startCumulativePnLUSD as NSDecimalNumber).doubleValue * fiatRate
            let end = (point.cumulativePnLUSD as NSDecimalNumber).doubleValue * fiatRate
            if start.isFinite {
                rawMin = min(rawMin, start)
                rawMax = max(rawMax, start)
            }
            if end.isFinite {
                rawMin = min(rawMin, end)
                rawMax = max(rawMax, end)
            }
        }
        guard rawMin < rawMax else {
            return WaterfallChartYAxis(minValue: 0, maxValue: 0, zeroFractionFromTop: 0.5)
        }
        return WaterfallChartYAxis(
            minValue: rawMin,
            maxValue: rawMax,
            zeroFractionFromTop: rawMax / (rawMax - rawMin),
        )
    }
    
    public func yFractionFromTop(for value: Double) -> Double {
        let span = maxValue - minValue
        guard span > 0, value.isFinite else {
            return zeroFractionFromTop
        }
        return min(max((maxValue - value) / span, 0), 1)
    }
    
}

public struct WalletBalanceDetailData: Equatable {
    
    public let currentTotalUSD: Decimal
    public let todayChange: WalletBalanceChange?
    public let valuePoints: [BalanceHistoryPoint]
    public let pnlPoints: [BalancePnLPoint]
    public let categoryBreakdown: [WalletAssetCategorySummary]
    
    // Value of the sample right before the window, one full range before the latest bucket. Nil for `all`.
    public let leadInValueUSD: Decimal?
    
    public var baselineValueUSD: Decimal? {
        if let leadInValueUSD, leadInValueUSD > 0 {
            leadInValueUSD
        } else {
            valuePoints.first(where: { $0.valueUSD > 0 })?.valueUSD
        }
    }
    
    public init(
        currentTotalUSD: Decimal,
        todayChange: WalletBalanceChange?,
        valuePoints: [BalanceHistoryPoint],
        pnlPoints: [BalancePnLPoint],
        categoryBreakdown: [WalletAssetCategorySummary],
        leadInValueUSD: Decimal?,
    ) {
        self.currentTotalUSD = currentTotalUSD
        self.todayChange = todayChange
        self.valuePoints = valuePoints
        self.pnlPoints = pnlPoints
        self.categoryBreakdown = categoryBreakdown
        self.leadInValueUSD = leadInValueUSD
    }
    
}

public struct PriceQuote: Equatable {
    
    public let timestampMilliseconds: Int64
    public let priceUSD: Decimal
    
    public init(timestampMilliseconds: Int64, priceUSD: Decimal) {
        self.timestampMilliseconds = timestampMilliseconds
        self.priceUSD = priceUSD
    }
    
}

public enum WalletBalanceCalculator {
    
    public static let hourMilliseconds = Int64(TimeInterval.hour * Double(MSEC_PER_SEC))
    public static let sixHourMilliseconds = Int64(6 * TimeInterval.hour * Double(MSEC_PER_SEC))
    public static let dayMilliseconds = Int64(TimeInterval.day * Double(MSEC_PER_SEC))
    public static let weekMilliseconds = Int64(TimeInterval.week * Double(MSEC_PER_SEC))
    public static let monthMilliseconds = Int64(TimeInterval.month * Double(MSEC_PER_SEC))
    
    private static let plainDecimalFormatStyle: Decimal.FormatStyle = .number
        .locale(.enUSPOSIX)
        .grouping(.never)
        .precision(.fractionLength(0...18))
    
    public static func floorToBucket(_ timestampMilliseconds: Int64, bucketMilliseconds: Int64) -> Int64 {
        let quotient = timestampMilliseconds / bucketMilliseconds
        let remainder = timestampMilliseconds % bucketMilliseconds
        let floored = (remainder < 0) ? (quotient - 1) : quotient
        return floored * bucketMilliseconds
    }
    
    // The same UTC date one month or one year before `dayBucket`, clamped to the end of shorter months.
    public static func calendarBucket(before dayBucket: Int64, unit: Calendar.Component) -> Int64 {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = Date(timeIntervalSince1970: TimeInterval(dayBucket) / Double(MSEC_PER_SEC))
        let start = calendar.date(byAdding: unit, value: -1, to: day)!
        return Int64(start.timeIntervalSince1970) * Int64(MSEC_PER_SEC)
    }
    
    // Samples for the last calendar year, `dayBucket` being today at 00:00 UTC: the baseline one day before the window,
    // the same date one year ago, then every regular weekly bucket up to today. Weekly buckets don't move from day to day,
    // so only the first two samples need new prices each day.
    public static func lastYearBuckets(dayBucket: Int64) -> [Int64] {
        let start = calendarBucket(before: dayBucket, unit: .year)
        let firstWeek = floorToBucket(start, bucketMilliseconds: weekMilliseconds) + weekMilliseconds
        return [start - dayMilliseconds, start] + stride(from: firstWeek, through: dayBucket, by: Int(weekMilliseconds))
    }
    
    // Samples for ALL starting at the first UTC hour boundary that includes `firstPositiveHour`.
    // Adapts step size for short histories (<1D hourly, <=1W 6-hour, <=1M daily, >1M weekly)
    // and downsamples uniformly to `maxBuckets` so price sync and display share one grid.
    public static func allBuckets(
        firstPositiveHour: Int64,
        now: Int64,
        maxBuckets: Int,
    ) -> [Int64] {
        let firstSample = firstPositiveHour + hourMilliseconds
        guard firstSample < now, maxBuckets >= 2 else {
            return []
        }
        let span = now - firstSample
        let step: Int64 = if span <= dayMilliseconds {
            hourMilliseconds
        } else if span <= weekMilliseconds {
            sixHourMilliseconds
        } else if span <= monthMilliseconds {
            dayMilliseconds
        } else {
            weekMilliseconds
        }
        let lastBucket = max(firstSample, floorToBucket(now, bucketMilliseconds: step))
        let firstAligned = floorToBucket(firstSample, bucketMilliseconds: step) + step
        var fullGrid = [firstSample]
        if firstAligned <= lastBucket {
            fullGrid.append(contentsOf: stride(from: firstAligned, through: lastBucket, by: Int(step)))
        }
        guard fullGrid.count > maxBuckets else {
            return fullGrid
        }
        return (0..<maxBuckets).map { index in
            fullGrid[index * (fullGrid.count - 1) / (maxBuckets - 1)]
        }
    }
    
    public static func localTodayChange(
        from series: BalanceHistorySeries,
        timeZone: TimeZone,
    ) -> WalletBalanceChange? {
        let valuePoints = series.valuePoints
        guard valuePoints.count >= 2, let first = valuePoints.first, let end = valuePoints.last else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let endDate = Date(timeIntervalSince1970: TimeInterval(end.timestampMilliseconds) / Double(MSEC_PER_SEC))
        let localDayStart = calendar.startOfDay(for: endDate)
        let startBucket = floorToBucket(
            Int64(localDayStart.timeIntervalSince1970 * Double(MSEC_PER_SEC)),
            bucketMilliseconds: hourMilliseconds,
        )
        let startValue: Decimal?
        // Local midnight in fractional-hour time zones can fall in the bucket just before the 1D window.
        if startBucket == first.timestampMilliseconds - hourMilliseconds {
            startValue = series.leadInValueUSD
        } else {
            startValue = valuePoints.first(where: { $0.timestampMilliseconds == startBucket })?.valueUSD
        }
        guard let start = startValue, start > 0 else {
            return nil
        }
        var adjustedEnd = end.valueUSD
        if let missing = series.missingPricesByTimestamp[startBucket] {
            let denominator = max(end.valueUSD, start + missing.missingAtTimestampUSD)
            let missingImpact = max(missing.missingAtTimestampUSD, missing.excludedEndValueUSD)
            // Hide Today's PnL only when unpriced midnight holdings represent >= 5% of portfolio value;
            // otherwise exclude those unquoted long-tail assets from the today delta.
            guard denominator > 0, missingImpact * 20 < denominator else {
                return nil
            }
            adjustedEnd = max(end.valueUSD - missing.excludedEndValueUSD, 0)
        }
        return balanceChangeWithPercentage(
            change: adjustedEnd - start,
            openingValue: start,
        )
    }
    
    public static func parseValidTimestampMilliseconds(_ raw: String?) -> Int64? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        var baseString = trimmed
        var milliseconds: Int64 = 0
        if let tIndex = trimmed.firstIndex(of: "T"),
           let dotIndex = trimmed[tIndex...].firstIndex(of: ".")
        {
            let fractionStart = trimmed.index(after: dotIndex)
            let tzIndex = trimmed[fractionStart...].firstIndex(where: { $0 == "Z" || $0 == "z" || $0 == "+" || $0 == "-" }) ?? trimmed.endIndex
            let fraction = trimmed[fractionStart..<tzIndex]
            let firstThree = fraction.prefix(3)
            let padded = firstThree + String(repeating: "0", count: max(0, 3 - firstThree.count))
            milliseconds = Int64(padded) ?? 0
            baseString = String(trimmed[..<dotIndex]) + String(trimmed[tzIndex...])
        }
        guard let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(baseString) else {
            return nil
        }
        let totalMilliseconds = Int64(floor(date.timeIntervalSince1970 * Double(MSEC_PER_SEC))) + milliseconds
        return totalMilliseconds > 0 ? totalMilliseconds : nil
    }
    
    public static func plainDecimalString(_ value: Decimal) -> String {
        value.formatted(plainDecimalFormatStyle)
    }
    
    public static func rounded(
        _ value: Decimal,
        scale: Int,
        mode: NSDecimalNumber.RoundingMode,
    ) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, scale, mode)
        return output
    }
    
    public static func balanceChangeWithPercentage(
        change: Decimal,
        openingValue: Decimal?,
    ) -> WalletBalanceChange? {
        guard let openingValue, openingValue > 0 else {
            return nil
        }
        let percentage = rounded(change * 100 / openingValue, scale: 2, mode: .plain)
        return WalletBalanceChange(changeUSD: change, percentage: percentage)
    }
    
    // Computes today's 24h value change and current total in USD:
    //   value_i = amount_i * price_i
    //   change_i = value_i - value_i / (1 + r_i)
    // Assets with r_i == nil, r_i == 0, or (1 + r_i) <= 0 contribute 0 to change but still count toward total.
    public static func todayChange(holdings: [WalletAssetHolding]) -> (changeUSD: Decimal, totalUSD: Decimal) {
        var change: Decimal = 0
        var total: Decimal = 0
        for holding in holdings {
            guard holding.amount > 0, holding.priceUSD > 0 else {
                continue
            }
            let value = holding.amount * holding.priceUSD
            total += value
            guard let ratio = holding.changeRatio, ratio != 0 else {
                continue
            }
            let base = 1 + ratio
            if base > 0 {
                change += value - rounded(value / base, scale: 8, mode: .plain)
            }
        }
        return (change, total)
    }
    
    public static func todayChangeWithPercentage(
        changeUSD: Decimal,
        totalUSD: Decimal,
    ) -> WalletBalanceChange? {
        let opening = totalUSD - changeUSD
        guard totalUSD > 0, opening > 0 else {
            return nil
        }
        let percentage = rounded(changeUSD * 100 / opening, scale: 2, mode: .plain)
        return WalletBalanceChange(changeUSD: changeUSD, percentage: percentage)
    }
    
    public static func buildCategoryBreakdown(
        holdingsByCategory: [WalletAssetCategory: [WalletAssetHolding]],
        hasCollectibles: Bool? = nil,
    ) -> [WalletAssetCategorySummary] {
        let shouldShowCollectibles = hasCollectibles
            ?? (holdingsByCategory[.collectibles] ?? []).contains { $0.amount > 0 }
        var rawByCategory: [(category: WalletAssetCategory, valueUSD: Decimal)] = []
        for category in WalletAssetCategory.allCases {
            let value = todayChange(holdings: holdingsByCategory[category] ?? []).totalUSD
            if category == .collectibles && (!shouldShowCollectibles || value <= 0) {
                continue
            }
            rawByCategory.append((category, value))
        }
        let totalValue = rawByCategory.reduce(Decimal.zero) { $0 + $1.valueUSD }
        return rawByCategory.map { item in
            let percentage: Decimal = if totalValue > 0 {
                rounded(item.valueUSD * 100 / totalValue, scale: 2, mode: .plain)
            } else {
                0
            }
            return WalletAssetCategorySummary(
                category: item.category,
                valueUSD: item.valueUSD,
                percentage: percentage,
            )
        }
    }
    
    public static func alignPricesToBuckets(
        quotes: [PriceQuote],
        buckets: [Int64],
    ) -> [(bucketAt: Int64, priceUSD: Decimal)] {
        let sortedQuotes = quotes
            .filter { $0.timestampMilliseconds > 0 && $0.priceUSD > 0 }
            .sorted { $0.timestampMilliseconds < $1.timestampMilliseconds }
        var priceIndex = 0
        return buckets.compactMap { bucket in
            while priceIndex < sortedQuotes.count, sortedQuotes[priceIndex].timestampMilliseconds <= bucket {
                priceIndex += 1
            }
            guard priceIndex > 0 else {
                return nil
            }
            return (bucket, sortedQuotes[priceIndex - 1].priceUSD)
        }
    }
    
    public static func peakAmountInWindow(
        sortedDeltas: [HourlyDeltaPoint],
        liveAmount: Decimal,
        windowStart: Int64,
    ) -> Decimal {
        var running: Decimal = 0
        var peak = max(liveAmount, 0)
        var deltaIndex = 0
        while deltaIndex < sortedDeltas.count, sortedDeltas[deltaIndex].bucketHour < windowStart {
            running += sortedDeltas[deltaIndex].deltaAmount
            deltaIndex += 1
        }
        if running > peak {
            peak = running
        }
        while deltaIndex < sortedDeltas.count {
            running += sortedDeltas[deltaIndex].deltaAmount
            if running > peak {
                peak = running
            }
            deltaIndex += 1
        }
        return peak
    }
    
    public static func firstPositiveHour(sortedDeltas: [HourlyDeltaPoint]) -> Int64? {
        var runningAmount: Decimal = 0
        for delta in sortedDeltas {
            runningAmount += delta.deltaAmount
            if delta.bucketHour > 0, runningAmount > 0 {
                return delta.bucketHour
            }
        }
        return nil
    }
    
    // Computes historical portfolio values (including transfers) and waterfall PnL (excluding net inflows):
    //   value(t_k) = sum_a amount_a(t_k) * price_a(t_k)
    //   netInflow(t_{k-1} -> t_k) = sum_a sum_{transfers j in the interval} amountChange_a(j) * price_a(j)
    //   intervalPnL(t_{k-1} -> t_k) = (value(t_k) - value(t_{k-1})) - netInflow(t_{k-1} -> t_k)
    // Transfers are priced at their own time, so an asset stops accruing PnL once it leaves the wallet. That price is
    // interpolated between the nearest known prices, using `finerPricesByAsset` for prices between two samples.
    //   cumPnL(t_i) = (value(t_i) - value(t_0)) - sum_{k=1..i} netInflow(t_{k-1} -> t_k)
    // An hourly delta covers transfers within [hour, hour + 1h), so a sample on the hour excludes that hour's delta.
    // When `hasLeadIn` is true (1D/1W/1M/1Y), timestamps[0] is the t_{-1} baseline and bar 0 runs from 0 to intervalPnL[0].
    // When `hasLeadIn` is false (ALL), leading zero values are trimmed and cumPnL[0] = 0 at the first positive sample.
    public static func computeValueAndPnLSeries(
        assets: [AssetBalanceSeries],
        storedPricesByAsset: [String: [AssetPriceHistory]],
        finerPricesByAsset: [String: [AssetPriceHistory]],
        timestamps: [Int64],
        endTime: Int64,
        trackedAssetIDs: Set<String>,
        hasLeadIn: Bool,
    ) -> BalanceHistorySeries {
        let empty = BalanceHistorySeries(
            valuePoints: [],
            pnlPoints: [],
            leadInValueUSD: nil,
            missingPricesByTimestamp: [:],
        )
        guard !assets.isEmpty, timestamps.count >= 2 else {
            return empty
        }
        guard timestamps.last == endTime else {
            return empty
        }
        for i in 1..<timestamps.count where timestamps[i - 1] >= timestamps[i] {
            return empty
        }
        
        var values = Array(repeating: Decimal.zero, count: timestamps.count)
        var intervalNetInflows = Array(repeating: Decimal.zero, count: timestamps.count)
        var intervalPnLs = Array(repeating: Decimal.zero, count: timestamps.count)
        var missingPricesByTimestamp: [Int64: BalanceHistorySeries.MissingPriceSummary] = [:]
        
        for asset in assets {
            let history = sortedValidPrices(storedPricesByAsset[asset.assetID] ?? [])
            let livePrice: Decimal? = asset.livePriceUSD > 0 ? asset.livePriceUSD : nil
            if history.isEmpty && livePrice == nil {
                continue
            }
            
            let isTracked = trackedAssetIDs.contains(asset.assetID)
            let liveEndValueUSD: Decimal = if let livePrice {
                max(asset.liveAmount, 0) * livePrice
            } else {
                0
            }
            let deltas = asset.sortedDeltas
            let finerHistory = deltas.isEmpty ? [] : sortedValidPrices(finerPricesByAsset[asset.assetID] ?? [])
            var deltaIndex = 0
            var runningAmount: Decimal = 0
            var priceIndex = 0
            var finerPriceIndex = 0
            var previousAmount: Decimal = 0
            var previousPrice: Decimal?
            
            for (index, time) in timestamps.enumerated() {
                let intervalStartAmount = runningAmount
                let intervalDeltaStart = deltaIndex
                while deltaIndex < deltas.count, deltas[deltaIndex].bucketHour < time {
                    runningAmount += deltas[deltaIndex].deltaAmount
                    deltaIndex += 1
                }
                let amountAtTime = (time == endTime) ? max(asset.liveAmount, 0) : max(runningAmount, 0)
                
                let priceAtTime: Decimal?
                if time == endTime, let livePrice {
                    priceAtTime = livePrice
                } else {
                    while priceIndex < history.count, history[priceIndex].bucketAt <= time {
                        priceIndex += 1
                    }
                    priceAtTime = priceIndex > 0 ? history[priceIndex - 1].priceUSD : nil
                }
                if isTracked, amountAtTime > 0, priceAtTime == nil, let livePrice {
                    let existing = missingPricesByTimestamp[time]
                    missingPricesByTimestamp[time] = BalanceHistorySeries.MissingPriceSummary(
                        missingAtTimestampUSD: (existing?.missingAtTimestampUSD ?? 0) + amountAtTime * livePrice,
                        excludedEndValueUSD: (existing?.excludedEndValueUSD ?? 0) + liveEndValueUSD,
                    )
                }
                
                let currentValue: Decimal = if let currentPrice = priceAtTime, amountAtTime > 0 {
                    amountAtTime * currentPrice
                } else {
                    0
                }
                values[index] += currentValue
                
                if index > 0 {
                    let previousValue: Decimal = if let prevPrice = previousPrice, previousAmount > 0 {
                        previousAmount * prevPrice
                    } else {
                        0
                    }
                    if let prevPrice = previousPrice, let currentPrice = priceAtTime {
                        let previousTime = timestamps[index - 1]
                        var heldAmount = previousAmount
                        var accumulatedAmount = intervalStartAmount
                        var segmentPrice = prevPrice
                        for delta in deltas[intervalDeltaStart..<deltaIndex] {
                            // The exact minute is unknown, so a transfer is placed in the middle of its hour.
                            let transferTime = min(max(delta.bucketHour + hourMilliseconds / 2, previousTime), time)
                            var lower = (bucketAt: previousTime, priceUSD: prevPrice)
                            var upper = (bucketAt: time, priceUSD: currentPrice)
                            while finerPriceIndex < finerHistory.count, finerHistory[finerPriceIndex].bucketAt <= transferTime {
                                finerPriceIndex += 1
                            }
                            if finerPriceIndex > 0, finerHistory[finerPriceIndex - 1].bucketAt > previousTime {
                                lower = finerHistory[finerPriceIndex - 1]
                            }
                            if finerPriceIndex < finerHistory.count, finerHistory[finerPriceIndex].bucketAt < time {
                                upper = finerHistory[finerPriceIndex]
                            }
                            let transferPrice = if upper.bucketAt > lower.bucketAt {
                                lower.priceUSD + (upper.priceUSD - lower.priceUSD)
                                    * Decimal(transferTime - lower.bucketAt) / Decimal(upper.bucketAt - lower.bucketAt)
                            } else {
                                upper.priceUSD
                            }
                            accumulatedAmount += delta.deltaAmount
                            let nextAmount = max(accumulatedAmount, 0)
                            intervalPnLs[index] += heldAmount * (transferPrice - segmentPrice)
                            intervalNetInflows[index] += (nextAmount - heldAmount) * transferPrice
                            heldAmount = nextAmount
                            segmentPrice = transferPrice
                        }
                        // The live balance can differ from the recorded transfers; the remainder is a flow at the sample price.
                        intervalPnLs[index] += heldAmount * (currentPrice - segmentPrice)
                        intervalNetInflows[index] += (amountAtTime - heldAmount) * currentPrice
                    } else {
                        // Asset entered or exited price coverage; treat valuation jump as flow rather than PnL.
                        intervalNetInflows[index] += currentValue - previousValue
                    }
                }
                
                previousAmount = amountAtTime
                previousPrice = priceAtTime
            }
        }
        
        if hasLeadIn {
            let leadInValueUSD = values[0]
            var valuePoints: [BalanceHistoryPoint] = []
            var pnlPoints: [BalancePnLPoint] = []
            valuePoints.reserveCapacity(timestamps.count - 1)
            pnlPoints.reserveCapacity(timestamps.count - 1)
            var runningCumPnL = Decimal.zero
            var runningCostBasis = leadInValueUSD
            for index in 1..<timestamps.count {
                valuePoints.append(BalanceHistoryPoint(timestampMilliseconds: timestamps[index], valueUSD: values[index]))
                let startCumPnL = runningCumPnL
                let intervalPnL = intervalPnLs[index]
                runningCumPnL += intervalPnL
                if intervalNetInflows[index] > 0 {
                    runningCostBasis += intervalNetInflows[index]
                }
                pnlPoints.append(
                    BalancePnLPoint(
                        timestampMilliseconds: timestamps[index],
                        startCumulativePnLUSD: startCumPnL,
                        cumulativePnLUSD: runningCumPnL,
                        intervalPnLUSD: intervalPnL,
                        cumulativeCostBasisUSD: runningCostBasis,
                    )
                )
            }
            return BalanceHistorySeries(
                valuePoints: valuePoints,
                pnlPoints: pnlPoints,
                leadInValueUSD: leadInValueUSD,
                missingPricesByTimestamp: missingPricesByTimestamp,
            )
        }
        
        guard let firstPositiveIndex = values.firstIndex(where: { $0 > 0 }),
              values.count - firstPositiveIndex >= 2
        else {
            return empty
        }
        var valuePoints: [BalanceHistoryPoint] = []
        var pnlPoints: [BalancePnLPoint] = []
        let count = timestamps.count - firstPositiveIndex
        valuePoints.reserveCapacity(count)
        pnlPoints.reserveCapacity(count)
        var runningCumPnL = Decimal.zero
        var runningCostBasis = values[firstPositiveIndex]
        valuePoints.append(BalanceHistoryPoint(timestampMilliseconds: timestamps[firstPositiveIndex], valueUSD: values[firstPositiveIndex]))
        pnlPoints.append(
            BalancePnLPoint(
                timestampMilliseconds: timestamps[firstPositiveIndex],
                startCumulativePnLUSD: 0,
                cumulativePnLUSD: 0,
                intervalPnLUSD: 0,
                cumulativeCostBasisUSD: runningCostBasis,
            )
        )
        for index in (firstPositiveIndex + 1)..<timestamps.count {
            valuePoints.append(BalanceHistoryPoint(timestampMilliseconds: timestamps[index], valueUSD: values[index]))
            let startCumPnL = runningCumPnL
            let intervalPnL = intervalPnLs[index]
            runningCumPnL += intervalPnL
            if intervalNetInflows[index] > 0 {
                runningCostBasis += intervalNetInflows[index]
            }
            pnlPoints.append(
                BalancePnLPoint(
                    timestampMilliseconds: timestamps[index],
                    startCumulativePnLUSD: startCumPnL,
                    cumulativePnLUSD: runningCumPnL,
                    intervalPnLUSD: intervalPnL,
                    cumulativeCostBasisUSD: runningCostBasis,
                )
            )
        }
        return BalanceHistorySeries(
            valuePoints: valuePoints,
            pnlPoints: pnlPoints,
            leadInValueUSD: nil,
            missingPricesByTimestamp: missingPricesByTimestamp,
        )
    }
    
    private static func sortedValidPrices(_ rows: [AssetPriceHistory]) -> [(bucketAt: Int64, priceUSD: Decimal)] {
        rows.compactMap { row in
            guard let price = Decimal(string: row.priceUSD, locale: .enUSPOSIX), price > 0 else {
                return nil
            }
            return (row.bucketAt, price)
        }
        .sorted { $0.bucketAt < $1.bucketAt }
    }
    
    public static func accumulateOutputDeltas(
        outputs: [Output],
        lastSequence: Int64,
        maxSequence: Int64?,
    ) -> (deltas: [PrivacyBalanceHistoryDAO.DeltaKey: Decimal], touchedKernelAssetIDs: Set<String>) {
        var deltas: [PrivacyBalanceHistoryDAO.DeltaKey: Decimal] = [:]
        var touchedKernelAssetIDs: Set<String> = []
        
        for output in outputs {
            let sequence = Int64(output.sequence)
            guard sequence > lastSequence else {
                continue
            }
            if let maxSequence, sequence > maxSequence {
                continue
            }
            guard output.inscriptionHash?.isEmpty ?? true else {
                continue
            }
            guard let amount = Decimal(string: output.amount, locale: .enUSPOSIX), amount > 0 else {
                continue
            }
            guard let createdMilliseconds = parseValidTimestampMilliseconds(output.createdAt) else {
                continue
            }
            let createdBucket = floorToBucket(createdMilliseconds, bucketMilliseconds: hourMilliseconds)
            let spentMilliseconds = parseValidTimestampMilliseconds(output.spentAt)
            let signedMilliseconds = parseValidTimestampMilliseconds(output.signedAt)
            let isSpent = output.state.caseInsensitiveCompare("spent") == .orderedSame
                || output.state.caseInsensitiveCompare(Output.State.signed.rawValue) == .orderedSame
                || spentMilliseconds != nil
                || signedMilliseconds != nil
            
            if isSpent {
                let effectiveSpentMilliseconds = spentMilliseconds
                    ?? signedMilliseconds
                    ?? parseValidTimestampMilliseconds(output.updatedAt)
                    ?? createdMilliseconds
                let spentBucket = floorToBucket(effectiveSpentMilliseconds, bucketMilliseconds: hourMilliseconds)
                // Outputs created and spent within the same UTC hour net to zero.
                if createdBucket == spentBucket {
                    continue
                }
                let createdKey = PrivacyBalanceHistoryDAO.DeltaKey(kernelAssetID: output.asset, bucketHour: createdBucket)
                deltas[createdKey, default: 0] += amount
                let spentKey = PrivacyBalanceHistoryDAO.DeltaKey(kernelAssetID: output.asset, bucketHour: spentBucket)
                deltas[spentKey, default: 0] -= amount
                touchedKernelAssetIDs.insert(output.asset)
            } else {
                let createdKey = PrivacyBalanceHistoryDAO.DeltaKey(kernelAssetID: output.asset, bucketHour: createdBucket)
                deltas[createdKey, default: 0] += amount
                touchedKernelAssetIDs.insert(output.asset)
            }
        }
        
        let nonZeroDeltas = deltas.filter { $0.value != 0 }
        return (nonZeroDeltas, touchedKernelAssetIDs)
    }
    
    public static func sumOutputAmountsByKernel(outputs: [OutputAmount]) -> [String: Decimal] {
        var totals: [String: Decimal] = [:]
        for output in outputs {
            guard output.inscriptionHash?.isEmpty ?? true else {
                continue
            }
            guard let amount = Decimal(string: output.amount, locale: .enUSPOSIX), amount > 0 else {
                continue
            }
            totals[output.asset, default: 0] += amount
        }
        return totals
    }
    
    public static func computeReconcileDiffs(
        allDeltas: [PrivacyBalanceHourlyDelta],
        liveBalancesByKernel: [String: Decimal],
    ) -> [String: Decimal] {
        var recordedSums: [String: Decimal] = [:]
        for delta in allDeltas {
            guard let amount = Decimal(string: delta.deltaAmount, locale: .enUSPOSIX) else {
                continue
            }
            recordedSums[delta.kernelAssetID, default: 0] += amount
        }
        var allAssets = Set(recordedSums.keys)
        allAssets.formUnion(liveBalancesByKernel.keys)
        var diffs: [String: Decimal] = [:]
        for kernelAssetID in allAssets {
            let liveBalance = liveBalancesByKernel[kernelAssetID] ?? 0
            let recorded = recordedSums[kernelAssetID] ?? 0
            let diff = liveBalance - recorded
            if diff != 0 {
                diffs[kernelAssetID] = diff
            }
        }
        return diffs
    }
    
}
