import Foundation
import MixinServices

final class SyncPrivacyBalanceHistoryJob: AsynchronousJob, @unchecked Sendable {
    
    enum UserInfoKey {
        static let didSchedulePreSync = "p"
    }
    
    static let didUpdateNotification = Notification.Name("one.mixin.messenger.SyncPrivacyBalanceHistoryJob.DidUpdate")
    
    private static let jobID = "sync-privacy-balance-history"
    private static let schedulingQueue = DispatchQueue(label: "one.mixin.messenger.SyncPrivacyBalanceHistory.Scheduling")
    private static let executionLock = NSLock()
    private static let reconcileCooldownLock = NSLock()
    private static let noOpReconcileCooldownInterval: TimeInterval = 1 * .minute
    private static var isRunning = false
    private static var noOpReconcileUntilByUser: (userID: String, until: Date)?
    
    private let pageLimit = 500
    private let maxRateLimitRetries = 5
    private let rateLimitBaseDelaySeconds: UInt64 = 1
    private let tokenFetchChunkSize = 100
    
    static func isInReconcileCooldown(userID: String) -> Bool {
        reconcileCooldownLock.withLock {
            guard let entry = noOpReconcileUntilByUser, entry.userID == userID else {
                return false
            }
            if entry.until > Date() {
                return true
            }
            noOpReconcileUntilByUser = nil
            return false
        }
    }
    
    static func clearReconcileCooldown() {
        reconcileCooldownLock.withLock {
            noOpReconcileUntilByUser = nil
        }
    }
    
    static func scheduleIfNeeded() {
        schedulingQueue.async {
            let userID = LoginManager.shared.account?.userID ?? ""
            guard !userID.isEmpty else {
                return
            }
            guard !ConcurrentJobQueue.shared.isExistJob(jodId: jobID) else {
                return
            }
            if WalletBalanceHistoryRepository.shared.shouldScheduleHistorySync(userID: userID) {
                ConcurrentJobQueue.shared.addJob(job: SyncPrivacyBalanceHistoryJob())
            }
        }
    }
    
    override func getJobId() -> String {
        Self.jobID
    }
    
    override func execute() -> Bool {
        guard LoginManager.shared.isLoggedIn else {
            return false
        }
        guard ReachabilityManger.shared.isReachable else {
            return false
        }
        let acquired = Self.executionLock.withLock { () -> Bool in
            guard !Self.isRunning else {
                return false
            }
            Self.isRunning = true
            return true
        }
        guard acquired else {
            return false
        }
        Task.detached {
            defer {
                Self.executionLock.withLock {
                    Self.isRunning = false
                }
                self.finishJob()
            }
            guard
                let userID = LoginManager.shared.account?.userID,
                !userID.isEmpty,
                let database = UserDatabase.current,
                let data = userID.data(using: .utf8),
                let membersHash = SHA3_256.hash(data: data)
            else {
                Logger.general.error(category: "SyncPrivacyBalanceHistory", message: "Invalid UID, give up")
                return
            }
            let shouldCommit: () -> Bool = {
                !self.isCancelled
                    && !MixinService.isStopProcessMessages
                    && LoginManager.shared.isLoggedIn
                    && LoginManager.shared.account?.userID == userID
                    && UserDatabase.current === database
            }
            let members = membersHash.hexEncodedString()
            let now = Int64(floor(Date().timeIntervalSince1970 * Double(MSEC_PER_SEC)))
            let currentHour = WalletBalanceCalculator.floorToBucket(
                now,
                bucketMilliseconds: WalletBalanceCalculator.hourMilliseconds
            )
            
            do {
                try AssetPriceHistoryDAO.shared.ensureCacheVersion(
                    database: database,
                    shouldCommit: shouldCommit,
                )
                guard try PrivacyBalanceHistoryDAO.shared.ensureHistoryVersion(
                    database: database,
                    shouldCommit: shouldCommit,
                ) else {
                    return
                }
            } catch is CancellationError {
                return
            } catch {
                Logger.general.error(category: "SyncPrivacyBalanceHistory", message: "Failed to prepare cache: \(error)")
                return
            }
            var existing = PrivacyBalanceHistoryDAO.shared.syncState(userID: userID, database: database)
            if let existingState = existing, existingState.anchorHour > 0 {
                do {
                    guard try PrivacyBalanceHistoryDAO.shared.clearAll(
                        database: database,
                        shouldCommit: shouldCommit,
                    ) else {
                        return
                    }
                } catch {
                    Logger.general.error(category: "SyncPrivacyBalanceHistory", message: "Failed to reset legacy state: \(error)")
                    return
                }
                existing = nil
            }
            let wasAlreadyCompleted = existing?.completed == true
            var state = existing ?? PrivacyBalanceSyncState(
                userID: userID,
                lastSequence: -1,
                anchorHour: 0,
                syncedToHour: 0,
                lastPrunedAt: 0,
                completed: false,
            )
            let mode = wasAlreadyCompleted ? "incremental" : "init"
            Logger.general.info(category: "SyncPrivacyBalanceHistory", message: "Start mode=\(mode), startSequence=\(state.lastSequence)")
            
            var touchedKernelAssets: Set<String> = []
            var changed = false
            var pages = 0
            var totalRawOutputs = 0
            
            do {
                while shouldCommit() {
                    let offset = state.lastSequence < 0 ? 0 : Int(state.lastSequence)
                    let rawOutputs = try await self.fetchOutputsPage(
                        members: members,
                        offset: offset,
                        asset: nil,
                        shouldCommit: shouldCommit,
                    )
                    pages += 1
                    totalRawOutputs += rawOutputs.count
                    
                    if rawOutputs.isEmpty {
                        if !state.completed || state.syncedToHour < currentHour {
                            let expectedLastSequence = state.lastSequence
                            let nextState = PrivacyBalanceSyncState(
                                userID: state.userID,
                                lastSequence: expectedLastSequence,
                                anchorHour: state.anchorHour,
                                syncedToHour: currentHour,
                                lastPrunedAt: state.lastPrunedAt,
                                completed: true,
                            )
                            let applied = try PrivacyBalanceHistoryDAO.shared.applyPageDeltas(
                                pageDeltas: [:],
                                expectedLastSequence: expectedLastSequence,
                                state: nextState,
                                database: database,
                                shouldCommit: shouldCommit,
                            )
                            guard applied else {
                                Logger.general.warn(category: "SyncPrivacyBalanceHistory", message: "Cursor or session changed concurrently, aborting")
                                return
                            }
                            state = nextState
                            if !wasAlreadyCompleted {
                                changed = true
                            }
                        }
                        break
                    }
                    
                    let expectedLastSequence = state.lastSequence
                    let pageMaxSequence = rawOutputs.map { Int64($0.sequence) }.max() ?? expectedLastSequence
                    let (pageDeltas, pageAssets) = WalletBalanceCalculator.accumulateOutputDeltas(
                        outputs: rawOutputs,
                        lastSequence: expectedLastSequence,
                        maxSequence: nil,
                    )
                    touchedKernelAssets.formUnion(pageAssets)
                    
                    let reachedEnd = rawOutputs.count < self.pageLimit || pageMaxSequence <= expectedLastSequence
                    let nextLastSequence = max(expectedLastSequence, pageMaxSequence)
                    let nextCompleted = state.completed || reachedEnd
                    let nextState = PrivacyBalanceSyncState(
                        userID: state.userID,
                        lastSequence: nextLastSequence,
                        anchorHour: state.anchorHour,
                        syncedToHour: reachedEnd ? currentHour : state.syncedToHour,
                        lastPrunedAt: state.lastPrunedAt,
                        completed: nextCompleted,
                    )
                    let applied = try PrivacyBalanceHistoryDAO.shared.applyPageDeltas(
                        pageDeltas: pageDeltas,
                        expectedLastSequence: expectedLastSequence,
                        state: nextState,
                        database: database,
                        shouldCommit: shouldCommit,
                    )
                    guard applied else {
                        Logger.general.warn(category: "SyncPrivacyBalanceHistory", message: "Cursor or session changed concurrently, aborting")
                        return
                    }
                    state = nextState
                    if !pageDeltas.isEmpty || (!wasAlreadyCompleted && state.completed) {
                        changed = true
                    }
                    if reachedEnd {
                        break
                    }
                }
                
                guard shouldCommit() else {
                    return
                }
                
                let allDeltas = state.completed ? PrivacyBalanceHistoryDAO.shared.allDeltas(database: database) : []
                if state.completed {
                    for delta in allDeltas {
                        touchedKernelAssets.insert(delta.kernelAssetID)
                    }
                }
                if !touchedKernelAssets.isEmpty {
                    let existingKernelIDs = TokenDAO.shared.existingKernelAssetIDs(
                        in: Array(touchedKernelAssets),
                        database: database,
                    )
                    let missingKernelIDs = touchedKernelAssets.filter { !existingKernelIDs.contains($0) }
                    if !missingKernelIDs.isEmpty {
                        var fetched: [MixinToken] = []
                        for chunk in Array(missingKernelIDs).slices(ofSize: self.tokenFetchChunkSize) {
                            guard shouldCommit() else {
                                return
                            }
                            do {
                                let tokens = try await SafeAPI.assets(ids: chunk)
                                guard shouldCommit() else {
                                    return
                                }
                                fetched.append(contentsOf: tokens)
                            } catch {
                                Logger.general.warn(category: "SyncPrivacyBalanceHistory", message: "Failed to resolve \(chunk.count) tokens: \(error)")
                            }
                        }
                        if !fetched.isEmpty {
                            let inserted = try TokenDAO.shared.insertOrIgnore(
                                assets: fetched,
                                database: database,
                                shouldCommit: shouldCommit,
                            )
                            guard inserted else {
                                return
                            }
                        }
                    }
                }
                
                var reconcileDiffCount = 0
                var reconciledAssetCount = 0
                var unresolvedDriftCount = 0
                if wasAlreadyCompleted,
                   state.completed,
                   let localLatestSequence = OutputDAO.shared.latestOutputSequence(database: database),
                   Int64(localLatestSequence) >= state.lastSequence
                {
                    let liveBalances = WalletBalanceCalculator.sumOutputAmountsByKernel(
                        outputs: OutputDAO.shared.unspentOutputAmounts(
                            upToSequence: state.lastSequence,
                            database: database,
                        )
                    )
                    let diffs = WalletBalanceCalculator.computeReconcileDiffs(
                        allDeltas: allDeltas,
                        liveBalancesByKernel: liveBalances,
                    )
                    reconcileDiffCount = diffs.count
                    for kernelAssetID in diffs.keys.sorted() {
                        guard shouldCommit() else {
                            return
                        }
                        var assetOffset = 0
                        var assetLastSequence: Int64 = -1
                        var rebuiltDeltas: [PrivacyBalanceHistoryDAO.DeltaKey: Decimal] = [:]
                        while true {
                            let page = try await self.fetchOutputsPage(
                                members: members,
                                offset: assetOffset,
                                asset: kernelAssetID,
                                shouldCommit: shouldCommit,
                            )
                            if page.isEmpty {
                                break
                            }
                            let pageMaxSequence = page.map { Int64($0.sequence) }.max() ?? assetLastSequence
                            let (pageDeltas, _) = WalletBalanceCalculator.accumulateOutputDeltas(
                                outputs: page,
                                lastSequence: assetLastSequence,
                                maxSequence: state.lastSequence,
                            )
                            for (key, delta) in pageDeltas {
                                rebuiltDeltas[key, default: 0] += delta
                            }
                            let reachedLimit = pageMaxSequence >= state.lastSequence
                            let reachedEnd = page.count < self.pageLimit || pageMaxSequence <= assetLastSequence
                            assetLastSequence = max(assetLastSequence, pageMaxSequence)
                            if reachedLimit || reachedEnd {
                                break
                            }
                            assetOffset = Int(assetLastSequence)
                        }
                        let result = try PrivacyBalanceHistoryDAO.shared.replaceAssetDeltas(
                            kernelAssetID: kernelAssetID,
                            deltas: rebuiltDeltas.filter { $0.value != 0 },
                            syncedToHour: currentHour,
                            userID: userID,
                            expectedLastSequence: state.lastSequence,
                            database: database,
                            shouldCommit: shouldCommit,
                        )
                        switch result {
                        case .aborted:
                            Logger.general.warn(category: "SyncPrivacyBalanceHistory", message: "Cursor or session changed during asset rebuild, aborting")
                            return
                        case .updated:
                            reconciledAssetCount += 1
                            changed = true
                        case .unchanged:
                            unresolvedDriftCount += 1
                        }
                    }
                    Self.reconcileCooldownLock.withLock {
                        if !diffs.isEmpty && reconciledAssetCount == 0 && unresolvedDriftCount > 0 {
                            Self.noOpReconcileUntilByUser = (
                                userID: userID,
                                until: Date().addingTimeInterval(Self.noOpReconcileCooldownInterval),
                            )
                        } else if Self.noOpReconcileUntilByUser?.userID == userID {
                            Self.noOpReconcileUntilByUser = nil
                        }
                    }
                }
                
                guard shouldCommit() else {
                    return
                }
                
                Logger.general.info(
                    category: "SyncPrivacyBalanceHistory",
                    message: "Done mode=\(mode), pages=\(pages), outputs=\(totalRawOutputs), deltas=\(allDeltas.count), reconcileDiffs=\(reconcileDiffCount), reconciledAssets=\(reconciledAssetCount), lastSequence=\(state.lastSequence)"
                )
                var didSchedulePreSync = false
                if state.completed {
                    didSchedulePreSync = ConcurrentJobQueue.shared.addJob(
                        job: SyncPrivacyBalancePriceHistoryJob.preSyncAll()
                    )
                }
                if changed {
                    NotificationCenter.default.post(
                        onMainThread: Self.didUpdateNotification,
                        object: self,
                        userInfo: [UserInfoKey.didSchedulePreSync: didSchedulePreSync],
                    )
                }
            } catch is CancellationError {
                return
            } catch MixinAPIError.response(MixinAPIResponseError.unauthorized) {
                Logger.general.error(category: "SyncPrivacyBalanceHistory", message: "Unauthorized, stop syncing")
            } catch let MixinAPIError.httpTransport(.responseValidationFailed(reason: .unacceptableStatusCode(code))) where code == 401 {
                Logger.general.error(category: "SyncPrivacyBalanceHistory", message: "HTTP 401, stop syncing")
            } catch {
                Logger.general.error(category: "SyncPrivacyBalanceHistory", message: "Failed to sync: \(error)")
            }
        }
        return true
    }
    
    private func fetchOutputsPage(
        members: String,
        offset: Int,
        asset: String?,
        shouldCommit: () -> Bool,
    ) async throws -> [Output] {
        var attempt = 0
        while true {
            guard shouldCommit() else {
                throw CancellationError()
            }
            do {
                let rawOutputs = try await SafeAPI.outputs(
                    members: members,
                    threshold: 1,
                    offset: offset,
                    limit: self.pageLimit,
                    state: nil,
                    asset: asset,
                )
                guard shouldCommit() else {
                    throw CancellationError()
                }
                return rawOutputs
            } catch MixinAPIError.response(MixinAPIResponseError.tooManyRequests) where attempt < self.maxRateLimitRetries {
                guard shouldCommit() else {
                    throw CancellationError()
                }
                try await Task.sleep(nanoseconds: (self.rateLimitBaseDelaySeconds << attempt) * NSEC_PER_SEC)
                attempt += 1
            } catch let MixinAPIError.httpTransport(.responseValidationFailed(reason: .unacceptableStatusCode(code)))
                where code == 429 && attempt < self.maxRateLimitRetries
            {
                guard shouldCommit() else {
                    throw CancellationError()
                }
                try await Task.sleep(nanoseconds: (self.rateLimitBaseDelaySeconds << attempt) * NSEC_PER_SEC)
                attempt += 1
            }
        }
    }
    
}
