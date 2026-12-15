import Foundation
import MixinServices

final class WalletBalanceHistoryRepository {
    
    private struct GranularitySpec {
        
        let granularity: Int
        let bucketMilliseconds: Int64
        let maxBuckets: Int
        let period: PriceHistoryPeriod
        let pruneWindow: Bool
        
        func lastBucket(now: Int64) -> Int64 {
            WalletBalanceCalculator.floorToBucket(now, bucketMilliseconds: bucketMilliseconds)
        }
        
        func windowStart(lastBucket: Int64) -> Int64 {
            lastBucket - Int64(maxBuckets - 1) * bucketMilliseconds
        }
        
    }
    
    static let shared = WalletBalanceHistoryRepository()
    
    private static let hourlyMaxBuckets = 24
    private static let hour6MaxBuckets = 28
    private static let dailyMaxBuckets = 30
    private static let weeklyMaxBuckets = 52
    private static let allMaxBuckets = 52
    private static let priceFetchParallelism = 4
    private static let minTrackedValueUSD: Decimal = 0.01
    
    private static let hourlySpec = GranularitySpec(
        granularity: AssetPriceHistory.Granularity.hourly.rawValue,
        bucketMilliseconds: WalletBalanceCalculator.hourMilliseconds,
        maxBuckets: hourlyMaxBuckets,
        period: .day,
        pruneWindow: true,
    )
    private static let hour6Spec = GranularitySpec(
        granularity: AssetPriceHistory.Granularity.hour6.rawValue,
        bucketMilliseconds: WalletBalanceCalculator.sixHourMilliseconds,
        maxBuckets: hour6MaxBuckets,
        period: .week,
        pruneWindow: true,
    )
    private static let dailySpec = GranularitySpec(
        granularity: AssetPriceHistory.Granularity.daily.rawValue,
        bucketMilliseconds: WalletBalanceCalculator.dayMilliseconds,
        maxBuckets: dailyMaxBuckets,
        period: .month,
        pruneWindow: true,
    )
    private static let weeklySpec = GranularitySpec(
        granularity: AssetPriceHistory.Granularity.weekly.rawValue,
        bucketMilliseconds: WalletBalanceCalculator.weekMilliseconds,
        maxBuckets: weeklyMaxBuckets,
        period: .year,
        pruneWindow: true,
    )
    private static let allSpec = GranularitySpec(
        granularity: AssetPriceHistory.Granularity.all.rawValue,
        bucketMilliseconds: WalletBalanceCalculator.weekMilliseconds,
        maxBuckets: allMaxBuckets,
        period: .all,
        pruneWindow: false,
    )
    
    private init() {}
    
    func shouldScheduleHistorySync(userID: String) -> Bool {
        guard let state = PrivacyBalanceHistoryDAO.shared.syncState(userID: userID) else {
            return true
        }
        if !state.completed {
            return true
        }
        let now = Int64(floor(Date().timeIntervalSince1970 * Double(MSEC_PER_SEC)))
        let currentHour = WalletBalanceCalculator.floorToBucket(
            now,
            bucketMilliseconds: WalletBalanceCalculator.hourMilliseconds
        )
        if currentHour > state.syncedToHour {
            return true
        }
        guard let localLatestSequence = OutputDAO.shared.latestOutputSequence(),
              Int64(localLatestSequence) >= state.lastSequence
        else {
            return false
        }
        let liveBalances = WalletBalanceCalculator.sumOutputAmountsByKernel(
            outputs: OutputDAO.shared.unspentOutputAmounts()
        )
        let diffs = WalletBalanceCalculator.computeReconcileDiffs(
            allDeltas: PrivacyBalanceHistoryDAO.shared.allDeltas(userID: userID),
            liveBalancesByKernel: liveBalances
        )
        return !diffs.isEmpty
    }
    
    func privacyTodaySummary() -> (change: WalletBalanceChange?, totalUSD: Decimal) {
        let holdings = Array(loadCategorizedPrivacySpotHoldings().holdingsByCategory.values.joined())
        let (change, total) = WalletBalanceCalculator.todayChange(holdings: holdings)
        let todayChange = WalletBalanceCalculator.todayChangeWithPercentage(changeUSD: change, totalUSD: total)
        return (todayChange, total)
    }
    
    // Strictly local-first 1D privacy wallet sparkline (<= 25 points), zero remote API requests.
    func privacySparkline(userID: String) -> [Double] {
        guard let assets = loadPrivacyAssetSeries(userID: userID), !assets.isEmpty else {
            return []
        }
        let (values, _) = computeLocalPrivacySeries(assets: assets, range: .day)
        let doubles = values.map { ($0.valueUSD as NSDecimalNumber).doubleValue }
        guard doubles.count >= 2, doubles.contains(where: { $0 > 0 }) else {
            return []
        }
        return doubles
    }
    
    // Strictly local-first privacy wallet balance detail for the selected range, zero remote API requests.
    func loadLocalPrivacyBalanceDetail(userID: String, range: BalanceHistoryRange) -> WalletBalanceDetailData {
        let categorized = loadCategorizedPrivacySpotHoldings()
        let categoryBreakdown = WalletBalanceCalculator.buildCategoryBreakdown(
            holdingsByCategory: categorized.holdingsByCategory,
            hasCollectibles: categorized.hasCollectibles,
        )
        let total = categoryBreakdown.reduce(Decimal.zero) { $0 + $1.valueUSD }
        let change = categoryBreakdown.reduce(Decimal.zero) { $0 + $1.todayChangeUSD }
        let todayChange = WalletBalanceCalculator.todayChangeWithPercentage(
            changeUSD: change,
            totalUSD: total
        )
        guard let assets = loadPrivacyAssetSeries(userID: userID), !assets.isEmpty else {
            return WalletBalanceDetailData(
                currentTotalUSD: total,
                todayChange: todayChange,
                valuePoints: [],
                pnlPoints: [],
                categoryBreakdown: categoryBreakdown,
            )
        }
        let (values, pnls) = computeLocalPrivacySeries(assets: assets, range: range)
        return WalletBalanceDetailData(
            currentTotalUSD: total,
            todayChange: todayChange,
            valuePoints: values,
            pnlPoints: pnls,
            categoryBreakdown: categoryBreakdown,
        )
    }
    
    // Incrementally backfills missing price buckets for privacy assets held at any point within
    // the requested range window. Returns true when local storage was updated, false when already up to date.
    func syncMissingPrivacyPricesIfNeeded(
        userID: String,
        range: BalanceHistoryRange,
        forceRefresh: Bool,
    ) async throws -> Bool {
        guard let assets = loadPrivacyAssetSeries(userID: userID), !assets.isEmpty else {
            return false
        }
        let spec = spec(for: range)
        let now = Int64(floor(Date().timeIntervalSince1970 * Double(MSEC_PER_SEC)))
        let lastBucket = spec.lastBucket(now: now)
        let windowStart = resolveWindowStart(spec: spec, assets: assets, lastBucket: lastBucket)
        let tracked: [(asset: AssetBalanceSeries, peakValue: Decimal)] = assets.compactMap { asset in
            guard let peakValue = trackedPeakValueUSD(asset: asset, windowStart: windowStart) else {
                return nil
            }
            return (asset, peakValue)
        }
        guard !tracked.isEmpty else {
            return false
        }
        let states = Dictionary(
            AssetPriceHistoryDAO.shared.syncStates(assetIDs: tracked.map(\.asset.assetID)).map { ($0.assetID, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        let pending = tracked
            .filter { item in
                let state = states[item.asset.assetID]
                let syncedTo = state?.syncedTo(granularity: spec.granularity) ?? 0
                let syncedFrom = state?.allSyncedFrom ?? 0
                let needsEarlierAllBackfill = spec.granularity == AssetPriceHistory.Granularity.all.rawValue
                    && (syncedFrom <= 0 || windowStart < syncedFrom)
                return forceRefresh || syncedTo <= 0 || syncedTo != lastBucket || needsEarlierAllBackfill
            }
            .sorted { $0.peakValue > $1.peakValue }
            .map(\.asset)
        guard !pending.isEmpty else {
            return false
        }
        
        var anyUpdated = false
        var firstError: Error?
        
        for chunk in pending.slices(ofSize: Self.priceFetchParallelism) {
            if Task.isCancelled || !LoginManager.shared.isLoggedIn || MixinService.isStopProcessMessages {
                break
            }
            let chunkResults = await withTaskGroup(of: Result<Bool, Error>.self) { group in
                for asset in chunk {
                    let initialState = states[asset.assetID]
                    group.addTask {
                        do {
                            let assetID = asset.assetID
                            let lastBucket = spec.lastBucket(now: now)
                            let syncedTo = initialState?.syncedTo(granularity: spec.granularity) ?? 0
                            let syncedFrom = initialState?.allSyncedFrom ?? 0
                            let needsEarlierAllBackfill = spec.granularity == AssetPriceHistory.Granularity.all.rawValue
                                && (syncedFrom <= 0 || windowStart < syncedFrom)
                            
                            let clockRolledBack = syncedTo > lastBucket
                            let fullWindow = forceRefresh || syncedTo <= 0 || clockRolledBack || syncedTo < windowStart || needsEarlierAllBackfill
                            let gapStart: Int64 = if fullWindow {
                                windowStart
                            } else {
                                min(
                                    max(
                                        windowStart,
                                        WalletBalanceCalculator.floorToBucket(syncedTo, bucketMilliseconds: spec.bucketMilliseconds) + spec.bucketMilliseconds
                                    ),
                                    lastBucket
                                )
                            }
                            let lookback = now - gapStart
                            let period: PriceHistoryPeriod = if spec.granularity == AssetPriceHistory.Granularity.hourly.rawValue {
                                .day
                            } else if fullWindow {
                                spec.period
                            } else if lookback <= WalletBalanceCalculator.dayMilliseconds - WalletBalanceCalculator.hourMilliseconds {
                                .day
                            } else if lookback <= 7 * WalletBalanceCalculator.dayMilliseconds - WalletBalanceCalculator.sixHourMilliseconds {
                                .week
                            } else if lookback <= 30 * WalletBalanceCalculator.dayMilliseconds - WalletBalanceCalculator.dayMilliseconds,
                                      spec.granularity != AssetPriceHistory.Granularity.hour6.rawValue
                            {
                                .month
                            } else {
                                spec.period
                            }
                            
                            let quotes: [PriceQuote]
                            do {
                                let history = try await RouteAPI.priceHistory(id: assetID, period: period)
                                quotes = history.prices.compactMap { item in
                                    guard item.timestamp > 0,
                                          let decimal = Decimal(string: item.price, locale: .enUSPOSIX),
                                          decimal > 0
                                    else {
                                        return nil
                                    }
                                    return PriceQuote(timestampMilliseconds: Int64(item.timestamp), priceUSD: decimal)
                                }
                            } catch MixinAPIError.response(.notFound) {
                                quotes = []
                            } catch let MixinAPIError.httpTransport(.responseValidationFailed(reason: .unacceptableStatusCode(code))) where code == 404 {
                                quotes = []
                            }
                            
                            let updated = try AssetPriceHistoryDAO.shared.updateSyncResult(assetID: assetID) { latest in
                                var clearGranularities: Set<Int> = []
                                var insertIgnoreItems: [AssetPriceHistory] = []
                                var upsertItems: [AssetPriceHistory] = []
                                var pruneCutoffs: [Int: Int64] = [:]
                                var nextState = latest
                                
                                func applyGranularity(_ targetSpec: GranularitySpec, targetWindowStart: Int64, force: Bool) {
                                    let targetLast = targetSpec.lastBucket(now: now)
                                    let currentNow = Int64(floor(Date().timeIntervalSince1970 * Double(MSEC_PER_SEC)))
                                    let currentLast = targetSpec.lastBucket(now: currentNow)
                                    let previousSynced = nextState.syncedTo(granularity: targetSpec.granularity)
                                    let targetRolledBack = previousSynced > currentLast
                                    let targetEarlierAllBackfill = targetSpec.granularity == AssetPriceHistory.Granularity.all.rawValue
                                        && (nextState.allSyncedFrom <= 0 || targetWindowStart < nextState.allSyncedFrom)
                                    if !targetRolledBack && previousSynced > targetLast {
                                        return
                                    }
                                    if !force && !targetEarlierAllBackfill && previousSynced == targetLast {
                                        return
                                    }
                                    let targetFull = force || previousSynced <= 0 || targetRolledBack || previousSynced < targetWindowStart || targetEarlierAllBackfill
                                    let nextBucket = WalletBalanceCalculator.floorToBucket(
                                        previousSynced,
                                        bucketMilliseconds: targetSpec.bucketMilliseconds
                                    ) + targetSpec.bucketMilliseconds
                                    let targetGapStart = (targetFull || nextBucket > targetLast) ? targetWindowStart : max(targetWindowStart, nextBucket)
                                    let buckets = Self.buildBuckets(from: targetGapStart, to: targetLast, step: targetSpec.bucketMilliseconds)
                                    var aligned = WalletBalanceCalculator.alignPricesToBuckets(quotes: quotes, buckets: buckets)
                                    if aligned.last?.bucketAt != targetLast && !quotes.isEmpty && asset.livePriceUSD > 0 {
                                        aligned.append((targetLast, asset.livePriceUSD))
                                    }
                                    let rows = aligned.map { item in
                                        AssetPriceHistory(
                                            assetID: assetID,
                                            granularity: targetSpec.granularity,
                                            bucketAt: item.bucketAt,
                                            priceUSD: WalletBalanceCalculator.plainDecimalString(item.priceUSD),
                                        )
                                    }
                                    let shouldClear = force || targetRolledBack || (targetFull && previousSynced > 0)
                                    if shouldClear {
                                        clearGranularities.insert(targetSpec.granularity)
                                        upsertItems.append(contentsOf: rows)
                                    } else {
                                        insertIgnoreItems.append(contentsOf: rows)
                                    }
                                    if targetSpec.pruneWindow {
                                        pruneCutoffs[targetSpec.granularity] = targetWindowStart
                                    }
                                    let updatedAllSyncedFrom: Int64? = if targetSpec.granularity == AssetPriceHistory.Granularity.all.rawValue {
                                        if targetFull || nextState.allSyncedFrom <= 0 {
                                            targetWindowStart
                                        } else {
                                            min(nextState.allSyncedFrom, targetWindowStart)
                                        }
                                    } else {
                                        nil
                                    }
                                    nextState = nextState.updating(
                                        granularity: targetSpec.granularity,
                                        syncedTo: targetLast,
                                        allSyncedFrom: updatedAllSyncedFrom,
                                    )
                                }
                                
                                applyGranularity(spec, targetWindowStart: windowStart, force: forceRefresh)
                                if period == .week && spec.granularity != AssetPriceHistory.Granularity.hourly.rawValue {
                                    applyGranularity(
                                        Self.hourlySpec,
                                        targetWindowStart: Self.hourlySpec.windowStart(lastBucket: Self.hourlySpec.lastBucket(now: now)),
                                        force: false
                                    )
                                }
                                if period == .year && spec.granularity != AssetPriceHistory.Granularity.daily.rawValue {
                                    applyGranularity(
                                        Self.dailySpec,
                                        targetWindowStart: Self.dailySpec.windowStart(lastBucket: Self.dailySpec.lastBucket(now: now)),
                                        force: false
                                    )
                                }
                                if clearGranularities.isEmpty,
                                   upsertItems.isEmpty,
                                   insertIgnoreItems.isEmpty,
                                   pruneCutoffs.isEmpty,
                                   nextState == latest
                                {
                                    return nil
                                }
                                return AssetPriceSyncMutation(
                                    clearGranularities: clearGranularities,
                                    insertIgnoreItems: insertIgnoreItems,
                                    upsertItems: upsertItems,
                                    pruneCutoffs: pruneCutoffs,
                                    syncState: nextState,
                                )
                            }
                            return .success(updated)
                        } catch {
                            return .failure(error)
                        }
                    }
                }
                var collected: [Result<Bool, Error>] = []
                for await result in group {
                    collected.append(result)
                }
                return collected
            }
            for result in chunkResults {
                switch result {
                case .success(let updated):
                    if updated {
                        anyUpdated = true
                    }
                case .failure(let error):
                    if firstError == nil {
                        firstError = error
                    }
                }
            }
        }
        
        if anyUpdated {
            if let firstError {
                Logger.general.warn(category: "WalletBalanceHistory", message: "Partial price sync error: \(firstError)")
            }
            return true
        }
        if let firstError {
            throw firstError
        }
        return false
    }
    
    private static func buildBuckets(from startBucket: Int64, to endBucket: Int64, step: Int64) -> [Int64] {
        guard startBucket <= endBucket, step > 0 else {
            return []
        }
        let count = Int((endBucket - startBucket) / step) + 1
        return (0..<count).map { startBucket + Int64($0) * step }
    }
    
    private func spec(for range: BalanceHistoryRange) -> GranularitySpec {
        switch range {
        case .day:
            Self.hourlySpec
        case .week:
            Self.hour6Spec
        case .month:
            Self.dailySpec
        case .year:
            Self.weeklySpec
        case .all:
            Self.allSpec
        }
    }
    
    private func resolveWindowStart(
        spec: GranularitySpec,
        assets: [AssetBalanceSeries],
        lastBucket: Int64,
    ) -> Int64 {
        if spec.pruneWindow {
            return spec.windowStart(lastBucket: lastBucket)
        }
        let earliest = assets
            .lazy
            .flatMap(\.sortedDeltas)
            .map(\.bucketHour)
            .filter { $0 > 0 }
            .min()
        guard let earliest else {
            return Self.weeklySpec.windowStart(lastBucket: lastBucket)
        }
        let floored = WalletBalanceCalculator.floorToBucket(earliest, bucketMilliseconds: spec.bucketMilliseconds)
        return min(floored, lastBucket)
    }
    
    private func loadPrivacyAssetSeries(userID: String) -> [AssetBalanceSeries]? {
        guard let state = PrivacyBalanceHistoryDAO.shared.syncState(userID: userID), state.completed else {
            return nil
        }
        let allDeltas = PrivacyBalanceHistoryDAO.shared.allDeltas(userID: userID)
        guard !allDeltas.isEmpty else {
            return []
        }
        let deltasByKernel = Dictionary(grouping: allDeltas, by: \.kernelAssetID)
        let liveBalances = loadLivePrivacyBalancesByKernel()
        var kernelIDs = Set(deltasByKernel.keys)
        if let liveBalances {
            kernelIDs.formUnion(liveBalances.keys)
        }
        let metas = TokenDAO.shared.privacyAssetMetas(kernelAssetIDs: Array(kernelIDs))
        var series: [AssetBalanceSeries] = []
        for meta in metas {
            if meta.hidden == true {
                continue
            }
            let sortedDeltas: [HourlyDeltaPoint] = (deltasByKernel[meta.kernelAssetID] ?? [])
                .compactMap { row in
                    guard let decimal = Decimal(string: row.deltaAmount, locale: .enUSPOSIX), decimal != 0 else {
                        return nil
                    }
                    return HourlyDeltaPoint(bucketHour: row.bucketHour, deltaAmount: decimal)
                }
                .sorted { $0.bucketHour < $1.bucketHour }
            let liveAmount: Decimal
            if let liveBalances {
                liveAmount = liveBalances[meta.kernelAssetID] ?? 0
            } else {
                liveAmount = max(Decimal(string: meta.balance, locale: .enUSPOSIX) ?? 0, 0)
            }
            if sortedDeltas.isEmpty && liveAmount <= 0 {
                continue
            }
            let livePrice = max(Decimal(string: meta.priceUSD, locale: .enUSPOSIX) ?? 0, 0)
            series.append(
                AssetBalanceSeries(
                    assetID: meta.assetID,
                    liveAmount: liveAmount,
                    livePriceUSD: livePrice,
                    sortedDeltas: sortedDeltas,
                )
            )
        }
        return series
    }
    
    private func computeLocalPrivacySeries(
        assets: [AssetBalanceSeries],
        range: BalanceHistoryRange,
    ) -> (valuePoints: [BalanceHistoryPoint], pnlPoints: [BalanceHistoryPoint]) {
        let spec = spec(for: range)
        let now = Int64(floor(Date().timeIntervalSince1970 * Double(MSEC_PER_SEC)))
        let lastBucket = spec.lastBucket(now: now)
        let windowStart = resolveWindowStart(spec: spec, assets: assets, lastBucket: lastBucket)
        let trackedAssetIDs = Array(
            Set(
                assets
                    .filter { trackedPeakValueUSD(asset: $0, windowStart: windowStart) != nil }
                    .map(\.assetID)
            )
        )
        
        let prices: [AssetPriceHistory] = if trackedAssetIDs.isEmpty {
            []
        } else {
            AssetPriceHistoryDAO.shared
                .pricesSince(assetIDs: trackedAssetIDs, granularity: spec.granularity, fromBucket: windowStart)
                .filter { $0.bucketAt <= lastBucket && $0.bucketAt <= now }
        }
        if prices.isEmpty && !trackedAssetIDs.isEmpty {
            let syncedIDs = Set(
                AssetPriceHistoryDAO.shared
                    .syncStates(assetIDs: trackedAssetIDs)
                    .filter { $0.syncedTo(granularity: spec.granularity) > 0 }
                    .map(\.assetID)
            )
            if syncedIDs.count < trackedAssetIDs.count {
                return ([], [])
            }
        }
        
        let gridBuckets = Self.buildBuckets(from: windowStart, to: lastBucket, step: spec.bucketMilliseconds)
        let ordered = Array(Set(gridBuckets.filter { $0 < now })).sorted()
        let fullHistorical = spec.pruneWindow ? Array(ordered.suffix(spec.maxBuckets)) : ordered
        let fullTimestamps = fullHistorical + [now]
        let (fullValues, fullPnLs) = WalletBalanceCalculator.computeValueAndPnLSeries(
            assets: assets,
            storedPricesByAsset: Dictionary(grouping: prices, by: \.assetID),
            timestamps: fullTimestamps,
            endTime: now,
        )
        if !spec.pruneWindow,
           fullHistorical.count > spec.maxBuckets,
           spec.maxBuckets >= 2,
           fullValues.count == fullTimestamps.count
        {
            let lastHistoricalIndex = fullHistorical.count - 1
            var sampledIndices: [Int] = []
            var seen: Set<Int> = []
            for i in 0..<spec.maxBuckets {
                let idx = i * lastHistoricalIndex / (spec.maxBuckets - 1)
                if seen.insert(idx).inserted {
                    sampledIndices.append(idx)
                }
            }
            sampledIndices.append(fullTimestamps.count - 1)
            return (
                sampledIndices.map { fullValues[$0] },
                sampledIndices.map { fullPnLs[$0] }
            )
        }
        return (fullValues, fullPnLs)
    }
    
    private func trackedPeakValueUSD(asset: AssetBalanceSeries, windowStart: Int64) -> Decimal? {
        guard asset.livePriceUSD > 0 else {
            return nil
        }
        let peakAmount = WalletBalanceCalculator.peakAmountInWindow(
            sortedDeltas: asset.sortedDeltas,
            liveAmount: asset.liveAmount,
            windowStart: windowStart,
        )
        guard peakAmount > 0 else {
            return nil
        }
        let peakValue = peakAmount * asset.livePriceUSD
        return peakValue >= Self.minTrackedValueUSD ? peakValue : nil
    }
    
    private func loadLivePrivacyBalancesByKernel() -> [String: Decimal]? {
        guard OutputDAO.shared.latestOutputSequence() != nil else {
            return nil
        }
        let outputs = OutputDAO.shared.unspentOutputAmounts()
        return WalletBalanceCalculator.sumOutputAmountsByKernel(outputs: outputs)
    }
    
    private struct CategorizedPrivacySpotHoldings {
        let holdingsByCategory: [WalletAssetCategory: [WalletAssetHolding]]
        let hasCollectibles: Bool
    }
    
    private func loadCategorizedPrivacySpotHoldings() -> CategorizedPrivacySpotHoldings {
        guard OutputDAO.shared.latestOutputSequence() != nil else {
            return CategorizedPrivacySpotHoldings(
                holdingsByCategory: [
                    .assets: toSpotHoldings(TokenDAO.shared.visibleAssetBalances()),
                    .collectibles: [],
                ],
                hasCollectibles: false,
            )
        }
        let unspentOutputs = OutputDAO.shared.unspentOutputAmounts()
        guard !unspentOutputs.isEmpty else {
            return CategorizedPrivacySpotHoldings(
                holdingsByCategory: [.assets: [], .collectibles: []],
                hasCollectibles: false,
            )
        }
        var assetOutputs: [OutputAmount] = []
        var collectibleOutputs: [OutputAmount] = []
        for output in unspentOutputs {
            let isCollectible = !(output.inscriptionHash?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            if isCollectible {
                collectibleOutputs.append(output)
            } else {
                assetOutputs.append(output)
            }
        }
        let assetBalancesByKernel = WalletBalanceCalculator.sumOutputAmountsByKernel(outputs: assetOutputs)
        let collectibleBalancesByKernel = WalletBalanceCalculator.sumOutputAmountsByKernel(outputs: collectibleOutputs)
        var kernelIDs = Set(assetBalancesByKernel.keys)
        kernelIDs.formUnion(collectibleBalancesByKernel.keys)
        let metasByKernel = Dictionary(
            TokenDAO.shared
                .privacyAssetMetas(kernelAssetIDs: Array(kernelIDs))
                .filter { $0.hidden != true }
                .map { ($0.kernelAssetID, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        let assetHoldings = toSpotHoldings(
            assetBalancesByKernel.compactMap { kernelID, balance in
                guard let meta = metasByKernel[kernelID] else {
                    return nil
                }
                return PrivacyAssetBalance(
                    assetID: meta.assetID,
                    balance: WalletBalanceCalculator.plainDecimalString(balance),
                    priceUSD: meta.priceUSD,
                    changeUSD: meta.changeUSD,
                )
            }
        )
        let collectibleHoldings = toSpotHoldings(
            collectibleBalancesByKernel.compactMap { kernelID, balance in
                guard let meta = metasByKernel[kernelID] else {
                    return nil
                }
                return PrivacyAssetBalance(
                    assetID: meta.assetID,
                    balance: WalletBalanceCalculator.plainDecimalString(balance),
                    priceUSD: meta.priceUSD,
                    changeUSD: meta.changeUSD,
                )
            }
        )
        return CategorizedPrivacySpotHoldings(
            holdingsByCategory: [
                .assets: assetHoldings,
                .collectibles: collectibleHoldings,
            ],
            hasCollectibles: !collectibleBalancesByKernel.isEmpty,
        )
    }
    
    private func toSpotHoldings(_ assets: [PrivacyAssetBalance]) -> [WalletAssetHolding] {
        var order: [String] = []
        var holdingsByAssetID: [String: WalletAssetHolding] = [:]
        for asset in assets {
            let balance = Decimal(string: asset.balance, locale: .enUSPOSIX) ?? 0
            let price = Decimal(string: asset.priceUSD, locale: .enUSPOSIX) ?? 0
            let changeRatio = Decimal(string: asset.changeUSD, locale: .enUSPOSIX)
            if let existing = holdingsByAssetID[asset.assetID] {
                holdingsByAssetID[asset.assetID] = WalletAssetHolding(
                    assetID: existing.assetID,
                    amount: existing.amount + balance,
                    priceUSD: existing.priceUSD > 0 ? existing.priceUSD : price,
                    changeRatio: existing.changeRatio ?? changeRatio,
                )
            } else {
                order.append(asset.assetID)
                holdingsByAssetID[asset.assetID] = WalletAssetHolding(
                    assetID: asset.assetID,
                    amount: balance,
                    priceUSD: price,
                    changeRatio: changeRatio,
                )
            }
        }
        return order.compactMap { holdingsByAssetID[$0] }
    }
    
}
