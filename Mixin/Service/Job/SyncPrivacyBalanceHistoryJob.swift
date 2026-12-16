import Foundation
import MixinServices

final class SyncPrivacyBalanceHistoryJob: AsynchronousJob, @unchecked Sendable {
    
    static let didUpdateNotification = Notification.Name("one.mixin.messenger.SyncPrivacyBalanceHistoryJob.DidUpdate")
    
    private let pageLimit = 500
    private let maxRateLimitRetries = 5
    private let rateLimitBaseDelaySeconds: UInt64 = 1
    private let tokenFetchChunkSize = 100
    
    override func getJobId() -> String {
        "sync-privacy-balance-history"
    }
    
    override func execute() -> Bool {
        guard LoginManager.shared.isLoggedIn else {
            return false
        }
        guard ReachabilityManger.shared.isReachable else {
            return false
        }
        Task.detached {
            defer {
                self.finishJob()
            }
            guard
                let userID = LoginManager.shared.account?.userID,
                !userID.isEmpty,
                let data = userID.data(using: .utf8),
                let membersHash = SHA3_256.hash(data: data)
            else {
                Logger.general.error(category: "SyncPrivacyBalanceHistory", message: "Invalid UID, give up")
                return
            }
            let members = membersHash.hexEncodedString()
            let now = Int64(floor(Date().timeIntervalSince1970 * Double(MSEC_PER_SEC)))
            let currentHour = WalletBalanceCalculator.floorToBucket(
                now,
                bucketMilliseconds: WalletBalanceCalculator.hourMilliseconds
            )
            
            do {
                try AssetPriceHistoryDAO.shared.ensureCacheVersion()
            } catch {
                Logger.general.error(category: "SyncPrivacyBalanceHistory", message: "Failed to prepare cache: \(error)")
                return
            }
            var existing = PrivacyBalanceHistoryDAO.shared.syncState(userID: userID)
            if let existingState = existing, existingState.anchorHour > 0 {
                PrivacyBalanceHistoryDAO.shared.clearAll()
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
                while LoginManager.shared.isLoggedIn && !MixinService.isStopProcessMessages && !self.isCancelled {
                    let offset = state.lastSequence < 0 ? 0 : Int(state.lastSequence)
                    let rawOutputs: [Output]
                    var attempt = 0
                    while true {
                        do {
                            rawOutputs = try await SafeAPI.outputs(
                                members: members,
                                threshold: 1,
                                offset: offset,
                                limit: self.pageLimit,
                                state: nil,
                                asset: nil,
                            )
                            break
                        } catch MixinAPIError.response(MixinAPIResponseError.tooManyRequests) where attempt < self.maxRateLimitRetries {
                            try await Task.sleep(nanoseconds: (self.rateLimitBaseDelaySeconds << attempt) * NSEC_PER_SEC)
                            attempt += 1
                        } catch let MixinAPIError.httpTransport(.responseValidationFailed(reason: .unacceptableStatusCode(code)))
                            where code == 429 && attempt < self.maxRateLimitRetries
                        {
                            try await Task.sleep(nanoseconds: (self.rateLimitBaseDelaySeconds << attempt) * NSEC_PER_SEC)
                            attempt += 1
                        }
                    }
                    pages += 1
                    totalRawOutputs += rawOutputs.count
                    
                    if rawOutputs.isEmpty {
                        if !state.completed || state.syncedToHour < currentHour {
                            state = PrivacyBalanceSyncState(
                                userID: state.userID,
                                lastSequence: state.lastSequence,
                                anchorHour: state.anchorHour,
                                syncedToHour: currentHour,
                                lastPrunedAt: state.lastPrunedAt,
                                completed: true,
                            )
                            try PrivacyBalanceHistoryDAO.shared.applyPageDeltas(pageDeltas: [:], state: state)
                            if !wasAlreadyCompleted {
                                changed = true
                            }
                        }
                        break
                    }
                    
                    let pageMaxSequence = rawOutputs.map { Int64($0.sequence) }.max() ?? state.lastSequence
                    let (pageDeltas, pageAssets) = WalletBalanceCalculator.accumulateOutputDeltas(
                        outputs: rawOutputs,
                        lastSequence: state.lastSequence
                    )
                    touchedKernelAssets.formUnion(pageAssets)
                    
                    let reachedEnd = rawOutputs.count < self.pageLimit || pageMaxSequence <= state.lastSequence
                    let nextLastSequence = max(state.lastSequence, pageMaxSequence)
                    let nextCompleted = state.completed || reachedEnd
                    state = PrivacyBalanceSyncState(
                        userID: state.userID,
                        lastSequence: nextLastSequence,
                        anchorHour: state.anchorHour,
                        syncedToHour: reachedEnd ? currentHour : state.syncedToHour,
                        lastPrunedAt: state.lastPrunedAt,
                        completed: nextCompleted,
                    )
                    try PrivacyBalanceHistoryDAO.shared.applyPageDeltas(pageDeltas: pageDeltas, state: state)
                    if !pageDeltas.isEmpty || (!wasAlreadyCompleted && state.completed) {
                        changed = true
                    }
                    if reachedEnd {
                        break
                    }
                }
                
                guard LoginManager.shared.isLoggedIn && !MixinService.isStopProcessMessages && !self.isCancelled else {
                    return
                }
                
                let allDeltas = state.completed ? PrivacyBalanceHistoryDAO.shared.allDeltas(userID: userID) : []
                if state.completed {
                    for delta in allDeltas {
                        touchedKernelAssets.insert(delta.kernelAssetID)
                    }
                }
                if !touchedKernelAssets.isEmpty {
                    let existingKernelIDs = TokenDAO.shared.existingKernelAssetIDs(in: Array(touchedKernelAssets))
                    let missingKernelIDs = touchedKernelAssets.filter { !existingKernelIDs.contains($0) }
                    if !missingKernelIDs.isEmpty {
                        var fetched: [MixinToken] = []
                        for chunk in Array(missingKernelIDs).slices(ofSize: self.tokenFetchChunkSize) {
                            if !LoginManager.shared.isLoggedIn || MixinService.isStopProcessMessages || self.isCancelled {
                                break
                            }
                            do {
                                let tokens = try await SafeAPI.assets(ids: chunk)
                                fetched.append(contentsOf: tokens)
                            } catch {
                                Logger.general.warn(category: "SyncPrivacyBalanceHistory", message: "Failed to resolve \(chunk.count) tokens: \(error)")
                            }
                        }
                        if !fetched.isEmpty && LoginManager.shared.isLoggedIn && !MixinService.isStopProcessMessages {
                            TokenDAO.shared.insertOrIgnore(assets: fetched)
                        }
                    }
                }
                
                var reconcileDiffCount = 0
                if wasAlreadyCompleted,
                   let localLatestSequence = OutputDAO.shared.latestOutputSequence(),
                   Int64(localLatestSequence) >= state.lastSequence
                {
                    let liveBalances = WalletBalanceCalculator.sumOutputAmountsByKernel(
                        outputs: OutputDAO.shared.unspentOutputAmounts()
                    )
                    let diffs = WalletBalanceCalculator.computeReconcileDiffs(
                        allDeltas: allDeltas,
                        liveBalancesByKernel: liveBalances
                    )
                    reconcileDiffCount = diffs.count
                    try PrivacyBalanceHistoryDAO.shared.applyReconcileDeltas(
                        diffs: diffs,
                        bucketHour: currentHour,
                        userID: userID
                    )
                    if !diffs.isEmpty {
                        changed = true
                    }
                }
                
                Logger.general.info(
                    category: "SyncPrivacyBalanceHistory",
                    message: "Done mode=\(mode), pages=\(pages), outputs=\(totalRawOutputs), deltas=\(allDeltas.count), reconcileDiffs=\(reconcileDiffCount), lastSequence=\(state.lastSequence)"
                )
                if changed {
                    NotificationCenter.default.post(onMainThread: Self.didUpdateNotification, object: self)
                }
                if state.completed {
                    ConcurrentJobQueue.shared.addJob(
                        job: SyncPrivacyBalancePriceHistoryJob.preSyncAll()
                    )
                }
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
    
}
