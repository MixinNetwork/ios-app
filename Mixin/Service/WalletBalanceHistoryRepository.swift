import Foundation
import MixinServices

final class WalletBalanceHistoryRepository: @unchecked Sendable {
    
    struct PrivacyBalanceChartSnapshot {
        
        let todayChange: WalletBalanceChange?
        let sparklineValues: [Double]
        let detailData: WalletBalanceDetailData?
        let canExpand: Bool
        
    }
    
    private struct PriceSyncKey: Hashable {
        
        let userID: String
        let range: BalanceHistoryRange
        
    }
    
    private struct InFlightPriceSync {
        
        let token: UUID
        let forceRefresh: Bool
        let task: Task<Bool, Error>
        
    }
    
    private struct GranularitySpec {
        
        let granularity: Int
        let bucketMilliseconds: Int64
        let maxBuckets: Int
        let pruneWindow: Bool
        var calendarUnit: Calendar.Component?
        
        // Calendar windows move every day, so their last bucket is today even when samples are weekly.
        func lastBucket(now: Int64) -> Int64 {
            WalletBalanceCalculator.floorToBucket(
                now,
                bucketMilliseconds: calendarUnit == nil ? bucketMilliseconds : WalletBalanceCalculator.dayMilliseconds,
            )
        }
        
        // The first drawn sample is exactly one day, week, month or year before the last bucket.
        // Fixed windows include one more lead-in bucket used only as the change baseline.
        func windowStart(lastBucket: Int64) -> Int64 {
            if let calendarUnit {
                return WalletBalanceCalculator.calendarBucket(before: lastBucket, unit: calendarUnit)
                    - WalletBalanceCalculator.dayMilliseconds
            }
            return lastBucket - Int64(pruneWindow ? maxBuckets + 1 : maxBuckets - 1) * bucketMilliseconds
        }
        
    }
    
    private struct ResolvedBuckets {
        
        let windowStart: Int64
        let lastBucket: Int64
        let buckets: [Int64]
        let isResampled: Bool
        
    }
    
    private enum PriceSyncError: Error {
        case unexpectedTickerCount(expected: Int, actual: Int)
    }

    static let shared = WalletBalanceHistoryRepository()
    
    private static let hourlyMaxBuckets = 24
    private static let hour6MaxBuckets = 28
    private static let dailyMaxBuckets = 30
    private static let weeklyMaxBuckets = 52
    private static let allMaxBuckets = 52
    private static let tickerBatchSize = 100
    private static let priceFetchParallelism = 4
    private static let minTrackedValueUSD: Decimal = 0.01
    
    private static let hourlySpec = GranularitySpec(
        granularity: AssetPriceHistory.Granularity.hourly.rawValue,
        bucketMilliseconds: WalletBalanceCalculator.hourMilliseconds,
        maxBuckets: hourlyMaxBuckets,
        pruneWindow: true,
    )
    private static let hour6Spec = GranularitySpec(
        granularity: AssetPriceHistory.Granularity.hour6.rawValue,
        bucketMilliseconds: WalletBalanceCalculator.sixHourMilliseconds,
        maxBuckets: hour6MaxBuckets,
        pruneWindow: true,
    )
    private static let dailySpec = GranularitySpec(
        granularity: AssetPriceHistory.Granularity.daily.rawValue,
        bucketMilliseconds: WalletBalanceCalculator.dayMilliseconds,
        maxBuckets: dailyMaxBuckets,
        pruneWindow: true,
        calendarUnit: .month,
    )
    private static let weeklySpec = GranularitySpec(
        granularity: AssetPriceHistory.Granularity.weekly.rawValue,
        bucketMilliseconds: WalletBalanceCalculator.weekMilliseconds,
        maxBuckets: weeklyMaxBuckets,
        pruneWindow: true,
        calendarUnit: .year,
    )
    private static let allSpec = GranularitySpec(
        granularity: AssetPriceHistory.Granularity.all.rawValue,
        bucketMilliseconds: WalletBalanceCalculator.weekMilliseconds,
        maxBuckets: allMaxBuckets,
        pruneWindow: false,
    )
    
    private let priceSyncLock = NSLock()
    private let selectionLock = NSLock()
    
    private var inFlightPriceSyncs: [PriceSyncKey: InFlightPriceSync] = [:]
    private var selectedRangeByUser: (userID: String, range: BalanceHistoryRange)?
    
    private init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(resetSelectedRange),
            name: LoginManager.didLogoutNotification,
            object: nil,
        )
    }
    
    func selectedRange(for userID: String) -> BalanceHistoryRange {
        guard !userID.isEmpty else {
            return .week
        }
        return selectionLock.withLock {
            if let entry = selectedRangeByUser, entry.userID == userID {
                return entry.range
            }
            return .week
        }
    }
    
    func setSelectedRange(_ range: BalanceHistoryRange, for userID: String) {
        guard !userID.isEmpty else {
            return
        }
        selectionLock.withLock {
            selectedRangeByUser = (userID, range)
        }
    }
    
    @objc func resetSelectedRange() {
        selectionLock.withLock {
            selectedRangeByUser = nil
        }
        SyncPrivacyBalanceHistoryJob.clearReconcileCooldown()
    }
    
    func shouldScheduleHistorySync(userID: String) -> Bool {
        guard let database = UserDatabase.current else {
            return false
        }
        guard (try? AssetPriceHistoryDAO.shared.ensureCacheVersion(
            database: database,
            shouldCommit: { UserDatabase.current === database },
        )) != nil else {
            return true
        }
        if PrivacyBalanceHistoryDAO.shared.needsHistoryVersionReset(database: database) {
            return true
        }
        guard let state = PrivacyBalanceHistoryDAO.shared.syncState(userID: userID, database: database) else {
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
        guard let localLatestSequence = OutputDAO.shared.latestOutputSequence(database: database) else {
            return false
        }
        if Int64(localLatestSequence) > state.lastSequence {
            return true
        }
        guard Int64(localLatestSequence) == state.lastSequence else {
            return false
        }
        if SyncPrivacyBalanceHistoryJob.isInReconcileCooldown(userID: userID) {
            return false
        }
        let liveBalances = WalletBalanceCalculator.sumOutputAmountsByKernel(
            outputs: OutputDAO.shared.unspentOutputAmounts(
                upToSequence: state.lastSequence,
                database: database,
            )
        )
        let diffs = WalletBalanceCalculator.computeReconcileDiffs(
            allDeltas: PrivacyBalanceHistoryDAO.shared.allDeltas(database: database),
            liveBalancesByKernel: liveBalances
        )
        return !diffs.isEmpty
    }
    
    // Strictly local-first privacy wallet chart snapshot for the selected range, zero remote API requests.
    func loadLocalPrivacyChartSnapshot(
        userID: String,
        isExpanded: Bool,
        selectedRange: BalanceHistoryRange,
    ) -> PrivacyBalanceChartSnapshot {
        let assetHoldings: [WalletAssetHolding]
        if OutputDAO.shared.latestOutputSequence() == nil {
            assetHoldings = toSpotHoldings(TokenDAO.shared.visibleAssetBalances())
        } else {
            let unspentOutputs = OutputDAO.shared.unspentOutputAmounts()
            if unspentOutputs.isEmpty {
                assetHoldings = []
            } else {
                let balancesByKernel = WalletBalanceCalculator.sumOutputAmountsByKernel(outputs: unspentOutputs)
                let metasByKernel = Dictionary(
                    TokenDAO.shared
                        .privacyAssetMetas(kernelAssetIDs: Array(balancesByKernel.keys))
                        .filter { $0.hidden != true }
                        .map { ($0.kernelAssetID, $0) },
                    uniquingKeysWith: { _, latest in latest }
                )
                assetHoldings = toSpotHoldings(
                    balancesByKernel.compactMap { kernelID, balance in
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
            }
        }
        let categoryBreakdown = WalletBalanceCalculator.buildCategoryBreakdown(
            holdingsByCategory: [
                .assets: assetHoldings,
                .collectibles: [],
            ],
            hasCollectibles: false,
        )
        let total = categoryBreakdown.reduce(Decimal.zero) { $0 + $1.valueUSD }
        let assets: [AssetBalanceSeries]
        if !userID.isEmpty,
           let database = UserDatabase.current,
           (try? AssetPriceHistoryDAO.shared.ensureCacheVersion(
               database: database,
               shouldCommit: { UserDatabase.current === database },
           )) != nil,
           let loadedAssets = loadPrivacyAssetSeries(userID: userID, database: database),
           !loadedAssets.isEmpty
        {
            assets = loadedAssets
        } else {
            assets = []
        }
        let series: BalanceHistorySeries
        let d1Series: BalanceHistorySeries
        if !assets.isEmpty, let database = UserDatabase.current {
            series = computeLocalPrivacySeries(assets: assets, range: selectedRange, database: database)
            if selectedRange == .day {
                d1Series = series
            } else {
                d1Series = computeLocalPrivacySeries(assets: assets, range: .day, database: database)
            }
        } else {
            series = BalanceHistorySeries(
                valuePoints: [],
                pnlPoints: [],
                leadInValueUSD: nil,
                missingPricesByTimestamp: [:],
            )
            d1Series = series
        }
        let todayChange = WalletBalanceCalculator.localTodayChange(from: d1Series, timeZone: .current)
        let sparklineValues = Self.sparklineValues(from: series.valuePoints)
        var canExpand = total > 0 || !sparklineValues.isEmpty
        if !canExpand && !assets.isEmpty, let database = UserDatabase.current {
            for range in BalanceHistoryRange.allCases.reversed() where range != selectedRange {
                let otherValues = computeLocalPrivacySeries(assets: assets, range: range, database: database).valuePoints
                if !Self.sparklineValues(from: otherValues).isEmpty {
                    canExpand = true
                    break
                }
            }
        }
        let detailData: WalletBalanceDetailData? = if isExpanded && canExpand {
            WalletBalanceDetailData(
                currentTotalUSD: total,
                todayChange: todayChange,
                valuePoints: series.valuePoints,
                pnlPoints: series.pnlPoints,
                categoryBreakdown: categoryBreakdown,
                leadInValueUSD: series.leadInValueUSD,
            )
        } else {
            nil
        }
        return PrivacyBalanceChartSnapshot(
            todayChange: todayChange,
            sparklineValues: sparklineValues,
            detailData: detailData,
            canExpand: canExpand,
        )
    }
    
    // Incrementally backfills missing price buckets for privacy assets held at any point within
    // the requested range window. Coalesces concurrent in-flight syncs per (userID, range).
    // Returns true when local storage was updated, false when already up to date.
    func syncMissingPrivacyPricesIfNeeded(
        userID: String,
        range: BalanceHistoryRange,
        forceRefresh: Bool,
    ) async throws -> Bool {
        while true {
            guard let database = UserDatabase.current else {
                throw CancellationError()
            }
            try Self.checkPriceSync(userID: userID, database: database)
            let key = PriceSyncKey(userID: userID, range: range)
            let action: (task: Task<Bool, Error>, shouldRetryAfterWait: Bool) = priceSyncLock.withLock {
                if let existing = inFlightPriceSyncs[key] {
                    let canReuse = !forceRefresh || existing.forceRefresh
                    return (existing.task, !canReuse)
                }
                let token = UUID()
                let task = Task { [self] () throws -> Bool in
                    defer {
                        self.priceSyncLock.withLock {
                            if self.inFlightPriceSyncs[key]?.token == token {
                                self.inFlightPriceSyncs.removeValue(forKey: key)
                            }
                        }
                    }
                    let shouldCommit: () -> Bool = {
                        !Task.isCancelled
                            && !MixinService.isStopProcessMessages
                            && LoginManager.shared.isLoggedIn
                            && LoginManager.shared.account?.userID == userID
                            && UserDatabase.current === database
                    }
                    try Self.checkPriceSync(userID: userID, database: database)
                    try AssetPriceHistoryDAO.shared.ensureCacheVersion(
                        database: database,
                        shouldCommit: shouldCommit,
                    )
                    guard let assets = loadPrivacyAssetSeries(userID: userID, database: database), !assets.isEmpty else {
                        return false
                    }
                    let spec = spec(for: range)
                    let now = Int64(floor(Date().timeIntervalSince1970 * Double(MSEC_PER_SEC)))
                    guard let resolved = resolveBuckets(
                        spec: spec,
                        assets: assets,
                        now: now,
                        database: database,
                    ) else {
                        return false
                    }
                    let windowStart = resolved.windowStart
                    let lastBucket = resolved.lastBucket
                    let buckets = resolved.buckets
                    let isResampled = resolved.isResampled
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
                        AssetPriceHistoryDAO.shared
                            .syncStates(assetIDs: tracked.map(\.asset.assetID), database: database)
                            .map { ($0.assetID, $0) },
                        uniquingKeysWith: { _, latest in latest }
                    )
                    let pending = tracked
                        .filter { item in
                            let state = states[item.asset.assetID]
                            let syncedTo = state?.syncedTo(granularity: spec.granularity) ?? 0
                            let syncedFrom = state?.allSyncedFrom ?? 0
                            let needsAllWindowSync = !spec.pruneWindow
                                && (syncedFrom <= 0 || syncedFrom != windowStart)
                            return forceRefresh || syncedTo <= 0 || syncedTo != lastBucket || needsAllWindowSync
                        }
                        .sorted { $0.peakValue > $1.peakValue }
                        .map(\.asset)
                    guard !pending.isEmpty else {
                        return false
                    }
                    
                    let cached = forceRefresh ? [:] : AssetPriceHistoryDAO.shared.cachedPrices(
                        assetIDs: pending.map(\.assetID),
                        buckets: Set(buckets),
                        preferredGranularity: spec.granularity,
                        database: database,
                    )
                    typealias Batch = (bucketAt: Int64, assetIDs: [String])
                    var batches: [Batch] = []
                    let ranges = pending.map { asset in
                        let state = states[asset.assetID]
                        let previous = state?.syncedTo(granularity: spec.granularity) ?? 0
                        let allSyncedFrom = state?.allSyncedFrom ?? 0
                        let fullWindow = forceRefresh || previous <= 0 || previous > lastBucket || previous < windowStart
                        return (assetID: asset.assetID, previous: previous, allSyncedFrom: allSyncedFrom, fullWindow: fullWindow)
                    }
                    for bucket in buckets {
                        let missing = ranges.compactMap { range -> String? in
                            guard cached[range.assetID]?[bucket] == nil else {
                                return nil
                            }
                            // Buckets at or before `previous` were already fetched; zero-price results are never stored,
                            // so re-requesting them would repeat on every incremental sync.
                            let needed = if range.fullWindow
                                || (!spec.pruneWindow && (isResampled || range.allSyncedFrom <= 0 || range.allSyncedFrom != windowStart))
                            {
                                true
                            } else {
                                bucket > range.previous || (spec.calendarUnit == .year && buckets.prefix(2).contains(bucket))
                            }
                            return needed ? range.assetID : nil
                        }
                        for chunk in missing.slices(ofSize: Self.tickerBatchSize) {
                            batches.append((bucket, chunk))
                        }
                    }
                    
                    var fetched: [String: [Int64: String]] = [:]
                    var failedAssetIDs: Set<String> = []
                    var firstError: Error?
                    typealias BatchResult = (Batch, Result<[TickerResponse], Error>)
                    let stopError = await withTaskGroup(of: BatchResult.self, returning: Error?.self) { group in
                        var iterator = batches.makeIterator()
                        var inFlight = 0
                        while true {
                            while inFlight < Self.priceFetchParallelism, let batch = iterator.next() {
                                group.addTask {
                                    let seconds = TimeInterval(batch.bucketAt) / Double(MSEC_PER_SEC)
                                    let offset = Date(timeIntervalSince1970: seconds).toUTCString()
                                    var retries = 0
                                    do {
                                        while true {
                                            try Self.checkPriceSync(userID: userID, database: database)
                                            do {
                                                let tickers = try await AssetAPI.tickers(assetIDs: batch.assetIDs, offset: offset)
                                                guard tickers.count == batch.assetIDs.count else {
                                                    throw PriceSyncError.unexpectedTickerCount(
                                                        expected: batch.assetIDs.count,
                                                        actual: tickers.count,
                                                    )
                                                }
                                                return (batch, .success(tickers))
                                            } catch MixinAPIError.response(MixinAPIResponseError.tooManyRequests) where retries < 3,
                                                    MixinAPIError.httpTransport(.responseValidationFailed(reason: .unacceptableStatusCode(429))) where retries < 3
                                            {
                                                try Self.checkPriceSync(userID: userID, database: database)
                                                try await Task.sleep(nanoseconds: NSEC_PER_SEC << retries)
                                                retries += 1
                                            }
                                        }
                                    } catch {
                                        return (batch, .failure(error))
                                    }
                                }
                                inFlight += 1
                            }
                            guard let (batch, result) = await group.next() else {
                                return nil
                            }
                            inFlight -= 1
                            switch result {
                            case .success(let tickers):
                                for (assetID, ticker) in zip(batch.assetIDs, tickers) {
                                    guard let price = Decimal(string: ticker.priceUsd, locale: .enUSPOSIX), price > 0 else {
                                        continue
                                    }
                                    fetched[assetID, default: [:]][batch.bucketAt] = WalletBalanceCalculator.plainDecimalString(price)
                                }
                            case .failure(let error):
                                if Self.shouldStopPriceSync(after: error) {
                                    group.cancelAll()
                                    return error
                                }
                                failedAssetIDs.formUnion(batch.assetIDs)
                                firstError = firstError ?? error
                            }
                            do {
                                try Self.checkPriceSync(userID: userID, database: database)
                            } catch {
                                group.cancelAll()
                                return error
                            }
                        }
                    }
                    if let stopError {
                        throw stopError
                    }
                    try Self.checkPriceSync(userID: userID, database: database)
                    let emptyAssetIDs = pending.map(\.assetID).filter {
                        !failedAssetIDs.contains($0) && fetched[$0] == nil && cached[$0] == nil
                    }
                    let existingIDs = Set(AssetPriceHistoryDAO.shared.pricesSince(
                        assetIDs: emptyAssetIDs,
                        granularity: spec.granularity,
                        fromBucket: 0,
                        database: database,
                    ).map(\.assetID))
                    var anyUpdated = false
                    for asset in pending {
                        try Self.checkPriceSync(userID: userID, database: database)
                        let assetID = asset.assetID
                        let complete = !failedAssetIDs.contains(assetID)
                        var prices = fetched[assetID] ?? [:]
                        if complete {
                            prices.merge(cached[assetID] ?? [:]) { current, _ in current }
                            if let latestBucket = buckets.last,
                               prices[latestBucket] == nil,
                               asset.livePriceUSD > 0,
                               !prices.isEmpty || existingIDs.contains(assetID)
                            {
                                prices[latestBucket] = WalletBalanceCalculator.plainDecimalString(asset.livePriceUSD)
                            }
                        } else if prices.isEmpty {
                            continue
                        }
                        let rows = prices.map { bucket, price in
                            AssetPriceHistory(assetID: assetID, granularity: spec.granularity, bucketAt: bucket, priceUSD: price)
                        }
                        do {
                            let updated = try AssetPriceHistoryDAO.shared.updateSyncResult(
                                assetID: assetID,
                                database: database,
                                shouldCommit: shouldCommit,
                            ) { latest in
                                let previous = latest.syncedTo(granularity: spec.granularity)
                                let current = Int64(floor(Date().timeIntervalSince1970 * Double(MSEC_PER_SEC)))
                                let currentLastBucket: Int64 = if spec.pruneWindow {
                                    spec.lastBucket(now: current)
                                } else {
                                    WalletBalanceCalculator.allBuckets(
                                        firstPositiveHour: windowStart - WalletBalanceCalculator.hourMilliseconds,
                                        now: current,
                                        maxBuckets: spec.maxBuckets,
                                    ).last ?? lastBucket
                                }
                                let rolledBack = previous > currentLastBucket
                                let allWindowChanged = !spec.pruneWindow
                                    && (latest.allSyncedFrom <= 0 || latest.allSyncedFrom != windowStart)
                                if !rolledBack && previous > lastBucket {
                                    return nil
                                }
                                if !forceRefresh && !allWindowChanged && previous == lastBucket {
                                    return nil
                                }
                                let clear = complete && (forceRefresh || rolledBack || (previous > 0 && previous < windowStart))
                                let allSyncedFrom: Int64? = spec.pruneWindow ? nil : windowStart
                                let next = complete ? latest.updating(
                                    granularity: spec.granularity,
                                    syncedTo: lastBucket,
                                    allSyncedFrom: allSyncedFrom,
                                ) : latest
                                return AssetPriceSyncMutation(
                                    clearGranularities: clear ? [spec.granularity] : [],
                                    insertIgnoreItems: clear ? [] : rows,
                                    upsertItems: clear ? rows : [],
                                    pruneCutoffs: complete && spec.pruneWindow ? [spec.granularity: windowStart] : [:],
                                    syncState: next,
                                )
                            }
                            anyUpdated = anyUpdated || updated
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            firstError = firstError ?? error
                        }
                    }
                    
                    if let firstError {
                        guard anyUpdated else {
                            throw firstError
                        }
                        Logger.general.warn(category: "WalletBalanceHistory", message: "Partial price sync error: \(firstError)")
                    }
                    return anyUpdated
                }
                inFlightPriceSyncs[key] = InFlightPriceSync(
                    token: token,
                    forceRefresh: forceRefresh,
                    task: task,
                )
                return (task, false)
            }
            if action.shouldRetryAfterWait {
                _ = try? await action.task.value
                continue
            }
            return try await action.task.value
        }
    }
    
    static func shouldStopPriceSync(after error: Error) -> Bool {
        switch error {
        case is CancellationError,
             MixinAPIError.response(MixinAPIResponseError.unauthorized),
             MixinAPIError.httpTransport(.responseValidationFailed(reason: .unacceptableStatusCode(401))):
            true
        default:
            false
        }
    }

    private static func checkPriceSync(
        userID: String,
        database: UserDatabase,
    ) throws(CancellationError) {
        guard !Task.isCancelled,
              !MixinService.isStopProcessMessages,
              LoginManager.shared.isLoggedIn,
              LoginManager.shared.account?.userID == userID,
              UserDatabase.current === database
        else {
            throw CancellationError()
        }
    }
    
    private static func sparklineValues(from valuePoints: [BalanceHistoryPoint]) -> [Double] {
        let doubles = valuePoints.map { ($0.valueUSD as NSDecimalNumber).doubleValue }
        guard doubles.count >= 2, doubles.contains(where: { $0 > 0 }) else {
            return []
        }
        return doubles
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
    
    private func resolveBuckets(
        spec: GranularitySpec,
        assets: [AssetBalanceSeries],
        now: Int64,
        database: UserDatabase,
    ) -> ResolvedBuckets? {
        if spec.pruneWindow {
            let lastBucket = spec.lastBucket(now: now)
            let windowStart = spec.windowStart(lastBucket: lastBucket)
            let buckets: [Int64]
            if spec.calendarUnit == .year {
                buckets = WalletBalanceCalculator.lastYearBuckets(dayBucket: lastBucket)
            } else if windowStart <= lastBucket, spec.bucketMilliseconds > 0 {
                let count = Int((lastBucket - windowStart) / spec.bucketMilliseconds) + 1
                buckets = (0..<count).map { windowStart + Int64($0) * spec.bucketMilliseconds }
            } else {
                buckets = []
            }
            return ResolvedBuckets(
                windowStart: windowStart,
                lastBucket: lastBucket,
                buckets: buckets,
                isResampled: false,
            )
        }
        let trackedAssetIDs = Set(
            assets
                .filter { trackedPeakValueUSD(asset: $0, windowStart: 0) != nil }
                .map(\.assetID)
        )
        let untrackedAssetIDs = Array(
            Set(
                assets
                    .map(\.assetID)
                    .filter { !trackedAssetIDs.contains($0) }
            )
        )
        let cachedPricedAssetIDs: Set<String> = if untrackedAssetIDs.isEmpty {
            []
        } else {
            Set(
                AssetPriceHistoryDAO.shared
                    .pricesSince(
                        assetIDs: untrackedAssetIDs,
                        granularity: spec.granularity,
                        fromBucket: 0,
                        database: database,
                    )
                    .compactMap { row in
                        guard let price = Decimal(string: row.priceUSD, locale: .enUSPOSIX), price > 0 else {
                            return nil
                        }
                        return row.assetID
                    }
            )
        }
        let candidateAssetIDs = trackedAssetIDs.union(cachedPricedAssetIDs)
        guard let earliest = assets
            .lazy
            .filter({ candidateAssetIDs.contains($0.assetID) })
            .compactMap({ WalletBalanceCalculator.firstPositiveHour(sortedDeltas: $0.sortedDeltas) })
            .min()
        else {
            return nil
        }
        let buckets = WalletBalanceCalculator.allBuckets(
            firstPositiveHour: earliest,
            now: now,
            maxBuckets: spec.maxBuckets,
        )
        guard let windowStart = buckets.first, let lastBucket = buckets.last else {
            return nil
        }
        return ResolvedBuckets(
            windowStart: windowStart,
            lastBucket: lastBucket,
            buckets: buckets,
            isResampled: buckets.count >= spec.maxBuckets,
        )
    }
    
    private func loadPrivacyAssetSeries(
        userID: String,
        database: UserDatabase,
    ) -> [AssetBalanceSeries]? {
        guard let state = PrivacyBalanceHistoryDAO.shared.syncState(userID: userID, database: database),
              state.completed
        else {
            return nil
        }
        let allDeltas = PrivacyBalanceHistoryDAO.shared.allDeltas(database: database)
        guard !allDeltas.isEmpty else {
            return []
        }
        let deltasByKernel = Dictionary(grouping: allDeltas, by: \.kernelAssetID)
        let liveBalances: [String: Decimal]?
        if OutputDAO.shared.latestOutputSequence(database: database) != nil {
            let outputs = OutputDAO.shared.unspentOutputAmounts(database: database)
            liveBalances = WalletBalanceCalculator.sumOutputAmountsByKernel(outputs: outputs)
        } else {
            liveBalances = nil
        }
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
        database: UserDatabase,
    ) -> BalanceHistorySeries {
        let empty = BalanceHistorySeries(
            valuePoints: [],
            pnlPoints: [],
            leadInValueUSD: nil,
            missingPricesByTimestamp: [:],
        )
        let spec = spec(for: range)
        let now = Int64(floor(Date().timeIntervalSince1970 * Double(MSEC_PER_SEC)))
        guard let resolved = resolveBuckets(
            spec: spec,
            assets: assets,
            now: now,
            database: database,
        ) else {
            return empty
        }
        let windowStart = resolved.windowStart
        let lastBucket = resolved.lastBucket
        let gridBuckets = resolved.buckets
        let trackedAssetIDs = Array(
            Set(
                assets
                    .filter { trackedPeakValueUSD(asset: $0, windowStart: windowStart) != nil }
                    .map(\.assetID)
            )
        )
        
        let priceQueryAssetIDs = spec.pruneWindow
            ? trackedAssetIDs
            : Array(Set(assets.map(\.assetID)))
        let prices: [AssetPriceHistory] = if priceQueryAssetIDs.isEmpty {
            []
        } else {
            AssetPriceHistoryDAO.shared
                .pricesSince(
                    assetIDs: priceQueryAssetIDs,
                    granularity: spec.granularity,
                    fromBucket: windowStart,
                    database: database,
                )
                .filter { $0.bucketAt <= lastBucket && $0.bucketAt <= now }
        }
        let finerPrices = (AssetPriceHistory.Granularity.hourly.rawValue..<spec.granularity).flatMap { granularity in
            AssetPriceHistoryDAO.shared
                .pricesSince(
                    assetIDs: priceQueryAssetIDs,
                    granularity: granularity,
                    fromBucket: windowStart,
                    database: database,
                )
        }
        if spec.pruneWindow {
            if prices.isEmpty && !trackedAssetIDs.isEmpty {
                let syncedIDs = Set(
                    AssetPriceHistoryDAO.shared
                        .syncStates(assetIDs: trackedAssetIDs, database: database)
                        .filter { $0.syncedTo(granularity: spec.granularity) > 0 }
                        .map(\.assetID)
                )
                if syncedIDs.count < trackedAssetIDs.count {
                    return empty
                }
            }
        } else if !trackedAssetIDs.isEmpty {
            let statesByAssetID = Dictionary(
                AssetPriceHistoryDAO.shared
                    .syncStates(assetIDs: trackedAssetIDs, database: database)
                    .map { ($0.assetID, $0) },
                uniquingKeysWith: { _, latest in latest }
            )
            let requiredBuckets = Set(gridBuckets)
            let positiveBucketsByAssetID: [String: Set<Int64>] = prices.reduce(into: [:]) { result, row in
                guard let price = Decimal(string: row.priceUSD, locale: .enUSPOSIX), price > 0 else {
                    return
                }
                result[row.assetID, default: []].insert(row.bucketAt)
            }
            for assetID in trackedAssetIDs {
                guard let state = statesByAssetID[assetID],
                      state.allSyncedTo > 0,
                      state.allSyncedFrom > 0
                else {
                    return empty
                }
                if state.allSyncedFrom != windowStart {
                    let cachedBuckets = positiveBucketsByAssetID[assetID] ?? []
                    if !requiredBuckets.isSubset(of: cachedBuckets) {
                        return empty
                    }
                }
            }
        }
        
        let fullTimestamps = gridBuckets.filter { $0 < now } + [now]
        return WalletBalanceCalculator.computeValueAndPnLSeries(
            assets: assets,
            storedPricesByAsset: Dictionary(grouping: prices, by: \.assetID),
            finerPricesByAsset: Dictionary(grouping: finerPrices, by: \.assetID),
            timestamps: fullTimestamps,
            endTime: now,
            trackedAssetIDs: Set(trackedAssetIDs),
            hasLeadIn: spec.pruneWindow,
        )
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
