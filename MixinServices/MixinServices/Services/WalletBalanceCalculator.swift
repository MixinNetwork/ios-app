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
    public let todayChangeUSD: Decimal
    
    public init(
        category: WalletAssetCategory,
        valueUSD: Decimal,
        percentage: Decimal,
        todayChangeUSD: Decimal,
    ) {
        self.category = category
        self.valueUSD = valueUSD
        self.percentage = percentage
        self.todayChangeUSD = todayChangeUSD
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

public struct WalletBalanceDetailData: Equatable {
    
    public let currentTotalUSD: Decimal
    public let todayChange: WalletBalanceChange?
    public let valuePoints: [BalanceHistoryPoint]
    public let pnlPoints: [BalanceHistoryPoint]
    public let categoryBreakdown: [WalletAssetCategorySummary]
    
    public init(
        currentTotalUSD: Decimal,
        todayChange: WalletBalanceChange?,
        valuePoints: [BalanceHistoryPoint],
        pnlPoints: [BalanceHistoryPoint],
        categoryBreakdown: [WalletAssetCategorySummary],
    ) {
        self.currentTotalUSD = currentTotalUSD
        self.todayChange = todayChange
        self.valuePoints = valuePoints
        self.pnlPoints = pnlPoints
        self.categoryBreakdown = categoryBreakdown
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
        var rawByCategory: [(category: WalletAssetCategory, valueUSD: Decimal, changeUSD: Decimal)] = []
        for category in WalletAssetCategory.allCases {
            let (change, value) = todayChange(holdings: holdingsByCategory[category] ?? [])
            if category == .collectibles && (!shouldShowCollectibles || value <= 0) {
                continue
            }
            rawByCategory.append((category, value, change))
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
                todayChangeUSD: item.changeUSD,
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
        while deltaIndex < sortedDeltas.count, sortedDeltas[deltaIndex].bucketHour <= windowStart {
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
    
    // Computes historical portfolio values and total value change from hourly UTXO deltas
    // and historical asset prices without adjusting for deposits or withdrawals:
    //   value(t_k) = sum_i amount_i(floorToHour(t_k)) * price_i(t_k)
    //   pnl(t_k)   = value(t_k) - value(t_0)
    public static func computeValueAndPnLSeries(
        assets: [AssetBalanceSeries],
        storedPricesByAsset: [String: [AssetPriceHistory]],
        timestamps: [Int64],
        endTime: Int64,
        trackedAssetIDs: Set<String>,
        trimLeadingZeroValues: Bool,
    ) -> (valuePoints: [BalanceHistoryPoint], pnlPoints: [BalanceHistoryPoint]) {
        guard !assets.isEmpty, timestamps.count >= 2 else {
            return ([], [])
        }
        guard timestamps.last == endTime else {
            return ([], [])
        }
        for i in 1..<timestamps.count where timestamps[i - 1] >= timestamps[i] {
            return ([], [])
        }
        
        var values = Array(repeating: Decimal.zero, count: timestamps.count)
        
        for asset in assets {
            let history: [(bucketAt: Int64, priceUSD: Decimal)] = (storedPricesByAsset[asset.assetID] ?? [])
                .compactMap { row in
                    guard let price = Decimal(string: row.priceUSD, locale: .enUSPOSIX), price > 0 else {
                        return nil
                    }
                    return (row.bucketAt, price)
                }
                .sorted { $0.bucketAt < $1.bucketAt }
            let livePrice: Decimal? = asset.livePriceUSD > 0 ? asset.livePriceUSD : nil
            if history.isEmpty && livePrice == nil {
                continue
            }
            
            let isTracked = trackedAssetIDs.contains(asset.assetID)
            let deltas = asset.sortedDeltas
            var deltaIndex = 0
            var runningAmount: Decimal = 0
            var priceIndex = 0
            
            for (index, time) in timestamps.enumerated() {
                let sampleHour = floorToBucket(time, bucketMilliseconds: hourMilliseconds)
                while deltaIndex < deltas.count, deltas[deltaIndex].bucketHour <= sampleHour {
                    runningAmount += deltas[deltaIndex].deltaAmount
                    deltaIndex += 1
                }
                let amountAtTime = (time == endTime) ? max(asset.liveAmount, 0) : max(runningAmount, 0)
                
                let priceAtTime: Decimal?
                if time == endTime, let livePrice {
                    priceAtTime = livePrice
                } else if !history.isEmpty {
                    if trimLeadingZeroValues, time < endTime, history[0].bucketAt > time {
                        priceAtTime = nil
                    } else {
                        while priceIndex < history.count - 1, history[priceIndex + 1].bucketAt <= time {
                            priceIndex += 1
                        }
                        priceAtTime = history[priceIndex].priceUSD
                    }
                } else if trimLeadingZeroValues, time < endTime, isTracked {
                    priceAtTime = nil
                } else {
                    priceAtTime = livePrice
                }
                
                if let currentPrice = priceAtTime, amountAtTime > 0 {
                    values[index] += amountAtTime * currentPrice
                }
            }
        }
        
        let startIndex: Int
        if trimLeadingZeroValues {
            guard let firstPositiveIndex = values.firstIndex(where: { $0 > 0 }),
                  values.count - firstPositiveIndex >= 2
            else {
                return ([], [])
            }
            startIndex = firstPositiveIndex
        } else {
            startIndex = 0
        }
        
        let baseIndex: Int?
        if trimLeadingZeroValues {
            baseIndex = startIndex
        } else {
            baseIndex = values.firstIndex(where: { $0 > 0 })
        }
        let baseValue = baseIndex.map { values[$0] } ?? .zero
        var valuePoints: [BalanceHistoryPoint] = []
        var pnlPoints: [BalanceHistoryPoint] = []
        valuePoints.reserveCapacity(timestamps.count - startIndex)
        pnlPoints.reserveCapacity(timestamps.count - startIndex)
        for index in startIndex..<timestamps.count {
            let timestamp = timestamps[index]
            let value = values[index]
            valuePoints.append(BalanceHistoryPoint(timestampMilliseconds: timestamp, valueUSD: value))
            let pnl: Decimal = if let baseIndex, index >= baseIndex {
                value - baseValue
            } else {
                .zero
            }
            pnlPoints.append(BalanceHistoryPoint(timestampMilliseconds: timestamp, valueUSD: pnl))
        }
        return (valuePoints, pnlPoints)
    }
    
    public static func accumulateOutputDeltas(
        outputs: [Output],
        lastSequence: Int64,
    ) -> (deltas: [PrivacyBalanceHistoryDAO.DeltaKey: Decimal], touchedKernelAssetIDs: Set<String>) {
        var deltas: [PrivacyBalanceHistoryDAO.DeltaKey: Decimal] = [:]
        var touchedKernelAssetIDs: Set<String> = []
        
        for output in outputs {
            let sequence = Int64(output.sequence)
            guard sequence > lastSequence else {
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
