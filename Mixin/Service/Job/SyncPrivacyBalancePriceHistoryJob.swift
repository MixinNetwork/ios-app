import Foundation
import MixinServices

final class SyncPrivacyBalancePriceHistoryJob: AsynchronousJob, @unchecked Sendable {
    
    enum UserInfoKey {
        static let range = "r"
        static let didUpdate = "u"
    }
    
    static let didFinishNotification = Notification.Name("one.mixin.messenger.SyncPrivacyBalancePriceHistoryJob.DidFinish")
    static let preSyncDefaultRange: BalanceHistoryRange = .week
    
    private static let preSyncRanges: [BalanceHistoryRange] = [preSyncDefaultRange, .day, .month, .year, .all]
    private static let preSyncAllJobID = "sync-privacy-balance-prices-all"
    
    private let ranges: [BalanceHistoryRange]
    private let forceRefresh: Bool
    private let jobIdentifier: String
    
    static func jobID(range: BalanceHistoryRange) -> String {
        "sync-privacy-balance-prices-\(range.rawValue)"
    }
    
    static func preSyncAll() -> SyncPrivacyBalancePriceHistoryJob {
        SyncPrivacyBalancePriceHistoryJob(
            ranges: preSyncRanges,
            forceRefresh: false,
            jobIdentifier: preSyncAllJobID,
        )
    }
    
    convenience init(range: BalanceHistoryRange, forceRefresh: Bool) {
        self.init(
            ranges: [range],
            forceRefresh: forceRefresh,
            jobIdentifier: Self.jobID(range: range),
        )
    }
    
    private init(ranges: [BalanceHistoryRange], forceRefresh: Bool, jobIdentifier: String) {
        self.ranges = ranges
        self.forceRefresh = forceRefresh
        self.jobIdentifier = jobIdentifier
        super.init()
    }
    
    override func getJobId() -> String {
        jobIdentifier
    }
    
    override func execute() -> Bool {
        guard LoginManager.shared.isLoggedIn, ReachabilityManger.shared.isReachable else {
            for range in ranges {
                NotificationCenter.default.post(
                    onMainThread: Self.didFinishNotification,
                    object: self,
                    userInfo: [
                        UserInfoKey.range: range,
                        UserInfoKey.didUpdate: false,
                    ]
                )
            }
            return false
        }
        let ranges = self.ranges
        let forceRefresh = self.forceRefresh
        Task.detached {
            defer {
                self.finishJob()
            }
            guard
                let userID = LoginManager.shared.account?.userID,
                !userID.isEmpty,
                !self.isCancelled,
                !MixinService.isStopProcessMessages
            else {
                for range in ranges {
                    NotificationCenter.default.post(
                        onMainThread: Self.didFinishNotification,
                        object: self,
                        userInfo: [
                            UserInfoKey.range: range,
                            UserInfoKey.didUpdate: false,
                        ]
                    )
                }
                return
            }
            for range in ranges {
                if self.isCancelled || MixinService.isStopProcessMessages || !LoginManager.shared.isLoggedIn {
                    break
                }
                var didUpdate = false
                var shouldStop = false
                do {
                    didUpdate = try await WalletBalanceHistoryRepository.shared.syncMissingPrivacyPricesIfNeeded(
                        userID: userID,
                        range: range,
                        forceRefresh: forceRefresh,
                    )
                } catch {
                    shouldStop = WalletBalanceHistoryRepository.shouldStopPriceSync(after: error)
                    Logger.general.warn(category: "SyncPrivacyBalancePrices", message: "Range \(range.rawValue) failed: \(error)")
                }
                NotificationCenter.default.post(
                    onMainThread: Self.didFinishNotification,
                    object: self,
                    userInfo: [
                        UserInfoKey.range: range,
                        UserInfoKey.didUpdate: didUpdate,
                    ]
                )
                if shouldStop {
                    break
                }
            }
        }
        return true
    }
    
}
