import Foundation
import MixinFoundation
import MixinStorage

actor ExpiredMessageScheduler {
    
    private static let sweepBatchSize = 100
    private static let maxSleepSeconds: TimeInterval = 3600
    private static let errorRetryDelay: Duration = .seconds(2)
    
    private let account: MessagingAccountContext
    private let lease: ExclusiveLease
    private let userStore: UserStore
    private let userDefaults: AccountUserDefaults
    private let attachmentPipeline: AttachmentTransferPipeline?
    private let eventBus: MessagingEventBus
    private let logger: MixinLogger
    
    private var isRunning = false
    private var loopTask: Task<Void, Never>?
    private var wakeContinuation: CheckedContinuation<Void, Never>?
    private var hasPendingWake = false
    
    init(
        account: MessagingAccountContext,
        lease: ExclusiveLease,
        userStore: UserStore,
        userDefaults: AccountUserDefaults,
        attachmentPipeline: AttachmentTransferPipeline?,
        eventBus: MessagingEventBus,
        logger: MixinLogger,
    ) {
        self.account = account
        self.lease = lease
        self.userStore = userStore
        self.userDefaults = userDefaults
        self.attachmentPipeline = attachmentPipeline
        self.eventBus = eventBus
        self.logger = logger
    }
    
    deinit {
        loopTask?.cancel()
        wakeContinuation?.resume()
    }
    
    func start() {
        guard !isRunning else {
            return
        }
        isRunning = true
        loopTask = Task { [weak self] in
            await self?.runLoop()
        }
    }
    
    func stop() async {
        isRunning = false
        let task = loopTask
        loopTask = nil
        task?.cancel()
        signalWake()
        await task?.value
    }
    
    func scheduleCheck() {
        guard isRunning else {
            return
        }
        signalWake()
    }
    
    @discardableResult
    func processExpiredMessagesNow() async throws(MessagingEngineError) -> Int {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        var totalDeleted = 0
        do {
            while !Task.isCancelled && lease.isActive {
                let result = try await sweepOneBatch()
                totalDeleted += result.deletedMessages.count
                if !result.hasMoreDue {
                    break
                }
            }
            if isRunning {
                signalWake()
            }
            return totalDeleted
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    private func runLoop() async {
        while isRunning && !Task.isCancelled {
            guard lease.isActive else {
                return
            }
            do {
                let result = try await sweepOneBatch()
                if result.hasMoreDue {
                    continue
                }
                guard let nextExpireAt = result.nextExpireAt else {
                    await waitForWake()
                    continue
                }
                let remaining = TimeInterval(nextExpireAt) - Date().timeIntervalSince1970
                if remaining <= 0 {
                    // Yield briefly before re-sweeping if the clock already passed nextExpireAt.
                    try? await Task.sleep(for: .milliseconds(50))
                    continue
                }
                let sleepSeconds = min(remaining, Self.maxSleepSeconds)
                await waitForWakeOrTimeout(.nanoseconds(Int64(sleepSeconds * TimeInterval(NSEC_PER_SEC))))
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    return
                }
                logger.warning(
                    category: "ExpiredMessageScheduler",
                    message: "Failed to sweep expired messages",
                    metadata: ["error": "\(error)"],
                )
                await waitForWakeOrTimeout(Self.errorRetryDelay)
            }
        }
    }
    
    private func sweepOneBatch() async throws -> UserStore.ExpiredMessageRemovalResult {
        let nowSeconds = Int64(Date().timeIntervalSince1970)
        let result = try await userStore.expiredMessages.removeExpiredMessages(
            asOf: nowSeconds,
            accountUserID: account.userID,
            limit: Self.sweepBatchSize,
        )
        await removeAttachments(of: result.deletedMessages)
        for (conversationID, items) in Dictionary(grouping: result.deletedMessages, by: \.message.conversationID) {
            let messageIDs = items.map(\.message.messageID)
            await clearPinBanner(conversationID: conversationID, messageIDs: messageIDs)
            await eventBus.emit(.messagesExpired(conversationID: conversationID, messageIDs: messageIDs))
        }
        return result
    }
    
    func delete(conversationID: String, messageIDs: [String]?, deleteConversation: Bool) async throws {
        let deleted = try await userStore.expiredMessages.delete(
            conversationID: conversationID,
            messageIDs: messageIDs,
            deleteConversation: deleteConversation,
            accountUserID: account.userID,
        )
        await removeAttachments(of: deleted.attachments)
        guard !deleted.messageIDs.isEmpty else {
            return
        }
        await clearPinBanner(conversationID: conversationID, messageIDs: deleted.messageIDs)
        await eventBus.emit(.messagesDeleted(conversationID: conversationID, messageIDs: deleted.messageIDs))
    }
    
    private func removeAttachments(of deleted: [UserStore.DeletedExpiredMessage]) async {
        // TODO: Persist file cleanup with the expiry transaction once jobs can resume it after restart.
        for item in deleted {
            if let attachmentPipeline {
                await attachmentPipeline.cancelTransfersAndRemoveFiles(
                    for: item.message,
                    transcriptChildIDs: item.transcriptChildIDs,
                )
            } else if lease.isActive {
                RecalledAttachment.remove(for: item.message, userStore: userStore, logger: logger)
            }
        }
    }
    
    private func clearPinBanner(conversationID: String, messageIDs: [String]) async {
        guard lease.isActive else {
            return
        }
        try? await PinBannerSupport.clearBannerIfMatching(
            referencedMessageIDs: messageIDs,
            conversationID: conversationID,
            userStore: userStore,
            userDefaults: userDefaults,
        )
    }
    
    private func signalWake() {
        if let continuation = wakeContinuation {
            wakeContinuation = nil
            continuation.resume()
        } else {
            hasPendingWake = true
        }
    }
    
    private func waitForWake() async {
        guard isRunning && !Task.isCancelled else {
            return
        }
        if hasPendingWake {
            hasPendingWake = false
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if !isRunning || Task.isCancelled || hasPendingWake {
                    hasPendingWake = false
                    continuation.resume()
                    return
                }
                wakeContinuation = continuation
            }
        } onCancel: {
            Task {
                await self.signalWake()
            }
        }
    }
    
    private func waitForWakeOrTimeout(_ delay: Duration) async {
        let sleeper = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
                await self?.signalWake()
            } catch {
                return
            }
        }
        await waitForWake()
        sleeper.cancel()
    }
    
}
