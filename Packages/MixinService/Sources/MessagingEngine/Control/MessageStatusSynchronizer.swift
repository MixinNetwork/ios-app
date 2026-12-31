import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport
import os

actor MessageStatusSynchronizer {
    
    private static let baseRetryDelay: Duration = .milliseconds(500)
    private static let maxRetryDelay: Duration = .seconds(15)
    
    private let account: MessagingAccountContext
    private let userStore: UserStore
    private let userDefaults: AccountUserDefaults
    private let httpClient: HTTPClient
    private let eventBus: MessagingEventBus
    private let logger: MixinLogger
    
    // Match the legacy default: keep a stable starting point for this login while the cursor is absent.
    private lazy var defaultStatusOffset: Int64 = {
        let date = userDefaults.user[.lastUpdateOrInstallDate] ?? Date()
        return date.nanosecond()
    }()
    
    private struct WeakExpiredScheduler {
        weak var scheduler: ExpiredMessageScheduler?
    }
    
    private var statusRefresh: (task: Task<Void, Never>, needsAnotherPass: Bool)?
    private let expiredMessageSchedulerBox = OSAllocatedUnfairLock(initialState: WeakExpiredScheduler())
    
    init(
        account: MessagingAccountContext,
        userStore: UserStore,
        userDefaults: AccountUserDefaults,
        httpClient: HTTPClient,
        eventBus: MessagingEventBus,
        logger: MixinLogger,
    ) {
        self.account = account
        self.userStore = userStore
        self.userDefaults = userDefaults
        self.httpClient = httpClient
        self.eventBus = eventBus
        self.logger = logger
    }
    
    deinit {
        statusRefresh?.task.cancel()
    }
    
    func stop() async {
        let task = statusRefresh?.task
        task?.cancel()
        await task?.value
    }
    
    @discardableResult
    func scheduleRefresh(retryTransientErrors: Bool) -> Task<Void, Never> {
        if let statusRefresh {
            self.statusRefresh?.needsAnotherPass = true
            return statusRefresh.task
        }
        let task = Task {
            defer { statusRefresh = nil }
            repeat {
                statusRefresh?.needsAnotherPass = false
                await refreshStatusPages(retryTransientErrors: retryTransientErrors)
            } while statusRefresh?.needsAnotherPass == true && !Task.isCancelled
        }
        statusRefresh = (task, false)
        return task
    }
    
    nonisolated func setExpiredMessageScheduler(_ scheduler: ExpiredMessageScheduler?) {
        expiredMessageSchedulerBox.withLock { $0.scheduler = scheduler }
    }
    
    @discardableResult
    func applyReceipt(_ data: BlazeMessageData) async throws(StorageError) -> Int64? {
        let didUpdateStatus = try await userStore.messages.updateStatus(
            id: data.messageID,
            status: data.status,
            accountUserID: account.userID,
        )
        if didUpdateStatus, let status = MessageStatus(rawValue: data.status) {
            await eventBus.emit(.messageStatusUpdated(messageID: data.messageID, status: status))
        }
        if data.status == MessageStatus.sent.rawValue {
            let scheduler = expiredMessageSchedulerBox.withLock { $0.scheduler }
            await scheduler?.scheduleCheck()
        }
        return Date(rfc3339: data.updatedAt)?.nanosecond()
    }
    
    private func refreshStatusPages(retryTransientErrors: Bool) async {
        var delay = Self.baseRetryDelay
        // Live receipts update the UI immediately. Only HTTP pagination confirms all earlier receipts.
        var statusOffset = userDefaults.crypto[.statusOffset] ?? defaultStatusOffset
        while !Task.isCancelled {
            do {
                let statuses = try await httpClient.messageStatuses(offset: statusOffset)
                var lastOffset: Int64?
                for data in statuses {
                    try Task.checkCancellation()
                    let offset = try await applyReceipt(data)
                    if let offset, offset > (lastOffset ?? statusOffset) {
                        userDefaults.crypto[.statusOffset] = offset
                        lastOffset = offset
                    }
                }
                guard let lastOffset else {
                    return
                }
                statusOffset = lastOffset
                delay = Self.baseRetryDelay
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    return
                }
                logger.warning(
                    category: "MessageStatusSynchronizer",
                    message: "Refresh status offset failed",
                    metadata: ["error": "\(error)"],
                )
                switch error {
                case HTTPClient.HTTPClientError.transportFailed,
                     HTTPClient.HTTPClientError.invalidResponse,
                     HTTPClient.HTTPClientError.unexpectedFailure,
                     HTTPClient.HTTPClientError.unacceptableStatusCode,
                     HTTPClient.HTTPClientError.requestDispatchDelayed:
                    guard retryTransientErrors else {
                        return
                    }
                    do {
                        try await Task.sleep(for: delay)
                    } catch {
                        return
                    }
                    delay = min(delay * 2, Self.maxRetryDelay)
                default:
                    return
                }
            }
        }
    }
    
}
