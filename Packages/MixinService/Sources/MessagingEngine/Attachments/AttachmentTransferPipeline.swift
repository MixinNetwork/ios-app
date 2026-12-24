import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

package actor AttachmentTransferPipeline {
    
    private struct AttachmentOwner: Sendable {
        let transcriptID: String?
        let messageID: String
        let conversationID: String?
        let category: String
        let content: String?
        let mediaName: String?
        let mediaURL: String?
        let mediaMimeType: String?
        let mediaKey: Data?
        let mediaDigest: Data?
        let mediaStatus: String?
        
        var attachmentID: String? {
            guard let content, !content.isEmpty else {
                return nil
            }
            if let extra = AttachmentExtra.decode(from: content) {
                return extra.attachmentID
            }
            return content
        }
    }
    
    private static let maxConcurrentUploads = 3
    private static let maxConcurrentTranscriptChildUploads = 3
    private static let maxConcurrentDownloads = 6
    private static let recoveryBatchSize = 5
    private static let maxOnDemandDownloadAttempts = 3
    private static let baseRetryDelay: Duration = .milliseconds(500)
    private static let maxRetryDelay: Duration = .seconds(15)
    private static let networkPollInterval: Duration = .seconds(2)
    private static let attachmentReuseWindowSeconds: TimeInterval = 24 * 60 * 60
    
    private let account: MessagingAccountContext
    private let process: ProcessProfile
    private let lease: ExclusiveLease
    private let userStore: UserStore
    private let userDefaults: AccountUserDefaults
    private let httpClient: HTTPClient
    private let transfers: AttachmentTransferMonitor
    private let uploader: AttachmentUploader
    private let downloader: AttachmentDownloader
    private let jobScheduler: JobScheduler
    private let storageLocation: AttachmentStorageLocation
    private let eventBus: MessagingEventBus
    private let logger: MixinLogger
    private let networkMonitor: NetworkPathMonitor
    
    private var isRunning = false
    private var uploadQueueTask: Task<Void, Never>?
    private var recoveryQueueTask: Task<Void, Never>?
    private var activeUploads: [String: Task<Void, Never>] = [:]
    private var activeDownloads: [AttachmentID: Task<Void, Never>] = [:]
    private var downloads = AttachmentDownloadQueue()
    private var userCancelledUploads: Set<String> = []
    private var userCancelledDownloads: Set<AttachmentID> = []
    private var uploadRetries: [String: (after: ContinuousClock.Instant, delay: Duration)] = [:]
    private var recoveryRetries: [String: (after: ContinuousClock.Instant, delay: Duration)] = [:]
    private var uploadWakeContinuation: CheckedContinuation<Void, Never>?
    private var hasPendingUploadWake = false
    private var recoveryWakeContinuation: CheckedContinuation<Void, Never>?
    private var hasPendingRecoveryWake = false
    
    init(
        account: MessagingAccountContext,
        process: ProcessProfile,
        lease: ExclusiveLease,
        userStore: UserStore,
        userDefaults: AccountUserDefaults,
        httpClient: HTTPClient,
        jobScheduler: JobScheduler,
        eventBus: MessagingEventBus,
        logger: MixinLogger,
    ) {
        self.account = account
        self.process = process
        self.lease = lease
        self.userStore = userStore
        self.userDefaults = userDefaults
        self.httpClient = httpClient
        let transfers = AttachmentTransferMonitor()
        self.transfers = transfers
        self.uploader = AttachmentUploader(httpClient: httpClient, eventBus: eventBus, transfers: transfers)
        self.downloader = AttachmentDownloader(httpClient: httpClient)
        self.jobScheduler = jobScheduler
        self.storageLocation = AttachmentStorageLocation(
            accountDirectoryURL: userStore.databaseURL.deletingLastPathComponent(),
        )
        self.eventBus = eventBus
        self.logger = logger
        self.networkMonitor = NetworkPathMonitor()
    }
    
    deinit {
        networkMonitor.stop()
        uploadQueueTask?.cancel()
        recoveryQueueTask?.cancel()
        uploadWakeContinuation?.resume()
        recoveryWakeContinuation?.resume()
    }
    
    func start() {
        guard !isRunning else {
            return
        }
        isRunning = true
        if process == .mainApp {
            startPendingDownloads()
            if userDefaults.user[.hasRestoreUploadAttachment] {
                userDefaults.user[.hasRestoreUploadAttachment] = false
            }
            networkMonitor.start { [weak self] status in
                guard status.isWiFiOrEthernet else {
                    return
                }
                Task { [weak self] in
                    await self?.wakeRecovery()
                }
            }
            uploadQueueTask = Task { [weak self] in
                await self?.runUploadQueueLoop()
            }
            recoveryQueueTask = Task { [weak self] in
                await self?.runRecoveryQueueLoop()
            }
        }
    }
    
    func stop() async {
        isRunning = false
        networkMonitor.stop()
        
        let uploadLoop = uploadQueueTask
        uploadQueueTask = nil
        uploadLoop?.cancel()
        
        let recoveryLoop = recoveryQueueTask
        recoveryQueueTask = nil
        recoveryLoop?.cancel()
        
        let uploads = Array(activeUploads.values)
        for task in uploads {
            task.cancel()
        }
        let downloads = Array(activeDownloads.values)
        for task in downloads {
            task.cancel()
        }
        self.downloads.stop()
        transfers.stop()
        
        signalUploadWake()
        signalRecoveryWake()
        
        await uploadLoop?.value
        await recoveryLoop?.value
        for task in uploads {
            await task.value
        }
        for task in downloads {
            await task.value
        }
        activeUploads.removeAll()
        activeDownloads.removeAll()
        userCancelledUploads.removeAll()
        userCancelledDownloads.removeAll()
        uploadRetries.removeAll()
        recoveryRetries.removeAll()
    }
    
    func wakeUploads() {
        signalUploadWake()
    }
    
    func wakeRecovery() {
        signalRecoveryWake()
    }
    
    func hasPendingUploadJobs() async throws(MessagingEngineError) -> Bool {
        do {
            let jobs = try await userStore.jobs.fetchNext(
                actions: [
                    Job.Action.uploadAttachment.rawValue,
                    Job.Action.uploadTranscriptAttachment.rawValue,
                ],
                limit: 1,
            )
            return !jobs.isEmpty
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func hasActiveOrPendingUploads() async throws(MessagingEngineError) -> Bool {
        if !activeUploads.isEmpty {
            return true
        }
        return try await hasPendingUploadJobs()
    }
    
    /// Bounded direct upload drain for Share Extension or foreground flush.
    func drainUploads(deadline: ContinuousClock.Instant) async throws(MessagingEngineError) {
        let clock = ContinuousClock()
        while !Task.isCancelled && clock.now < deadline {
            guard lease.isActive else {
                throw .lifecycleInterrupted
            }
            let jobs: [Job]
            do {
                jobs = try await userStore.jobs.fetchNext(
                    actions: [
                        Job.Action.uploadAttachment.rawValue,
                        Job.Action.uploadTranscriptAttachment.rawValue,
                    ],
                    limit: 16,
                )
            } catch {
                throw MessagingEngineError.map(error)
            }
            guard !Task.isCancelled, clock.now < deadline else {
                break
            }
            guard !jobs.isEmpty else {
                updateShareExtensionRestoreFlagIfNeeded(hasPendingUploads: false)
                return
            }
            let now = clock.now
            var earliestRetry: ContinuousClock.Instant?
            var nextJob: Job?
            for candidate in jobs {
                if activeUploads[candidate.messageID ?? candidate.jobID] != nil {
                    continue
                }
                if let retry = uploadRetries[candidate.jobID], retry.after > now {
                    if earliestRetry == nil || retry.after < earliestRetry! {
                        earliestRetry = retry.after
                    }
                    continue
                }
                nextJob = candidate
                break
            }
            if let job = nextJob {
                let task = startUploadTask(job)
                await withTaskCancellationHandler {
                    await task.value
                } onCancel: {
                    task.cancel()
                }
            } else if let earliestRetry {
                let target = earliestRetry < deadline ? earliestRetry : deadline
                let wait = clock.now.duration(to: target)
                guard wait > .zero else {
                    break
                }
                try? await Task.sleep(for: wait)
            } else if let upload = activeUploads.values.first {
                await withTaskCancellationHandler {
                    await upload.value
                } onCancel: {
                    upload.cancel()
                }
            } else {
                break
            }
        }
        if process == .shareExtension && lease.isActive {
            let remaining = (try? await hasPendingUploadJobs()) ?? true
            updateShareExtensionRestoreFlagIfNeeded(hasPendingUploads: remaining)
        }
        if Task.isCancelled {
            throw .lifecycleInterrupted
        }
    }
    
    private func updateShareExtensionRestoreFlagIfNeeded(hasPendingUploads: Bool) {
        guard process == .shareExtension, lease.isActive else {
            return
        }
        userDefaults.user[.hasRestoreUploadAttachment] = hasPendingUploads
    }
    
    package func allowsAutomaticDownload(of directory: AttachmentStorageDirectory) -> Bool {
        guard isRunning, lease.isActive else {
            return false
        }
        let value: Int
        switch directory {
        case .photos:
            value = userDefaults.user[.autoDownloadPhotosRawValue]
        case .videos:
            value = userDefaults.user[.autoDownloadVideosRawValue]
        case .files:
            value = userDefaults.user[.autoDownloadFilesRawValue]
        case .audios:
            return true
        }
        let preference = AppGroupUserDefaults.User.AutoDownload(rawValue: value) ?? .never
        return preference.allowsDownload(isWiFi: networkMonitor.currentStatus?.isWiFiOrEthernet == true)
    }
    
    package func state(for key: AttachmentID) async throws -> AttachmentTransferState {
        guard isRunning, lease.isActive else {
            throw MessagingEngineError.lifecycleInterrupted
        }
        if let current = transfers.state(for: key) {
            return current
        }
        let owner = try await loadDownloadOwner(key: key, includeCompleted: true)
        guard isRunning, lease.isActive else {
            throw MessagingEngineError.lifecycleInterrupted
        }
        if let current = transfers.state(for: key) {
            return current
        }
        guard let owner else {
            return .idle
        }
        switch owner.mediaStatus.flatMap(MediaStatus.init(rawValue:)) {
        case .done, .read:
            if let name = owner.mediaURL, let url = resolvedDownloadURL(for: owner, filename: name),
               FileManager.default.fileExists(atPath: url.path) {
                return .completed(url)
            }
            return .idle
        case .expired:
            return .expired
        case .canceled:
            return .cancelled
        case .pending, nil:
            return .idle
        }
    }
    
    package func states(for key: AttachmentID) async throws -> AsyncStream<AttachmentTransferState> {
        let initial = try await state(for: key)
        guard isRunning, lease.isActive else {
            throw MessagingEngineError.lifecycleInterrupted
        }
        return transfers.states(for: key, initial: initial)
    }
    
    package func download(
        _ key: AttachmentID,
        priority: AttachmentPriority,
    ) async throws -> URL {
        try Task.checkCancellation()
        if priority == .userInitiated {
            try await markPending(key)
        }
        try Task.checkCancellation()
        guard !key.messageID.isEmpty else {
            throw MessagingEngineError.invalidMessage("Message ID must not be empty")
        }
        guard isRunning, lease.isActive else {
            throw MessagingEngineError.lifecycleInterrupted
        }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                enqueue(
                    key,
                    priority: priority,
                    recoverJobID: nil,
                    consumer: .init(id: id, continuation: continuation),
                )
            }
        } onCancel: {
            Task { await self.release(id, for: key) }
        }
    }
    
    package func startDownload(_ key: AttachmentID, priority: AttachmentPriority) async throws {
        try await markPending(key)
        try Task.checkCancellation()
        guard lease.isActive, isRunning else {
            throw MessagingEngineError.lifecycleInterrupted
        }
        enqueue(key, priority: priority, recoverJobID: nil, consumer: nil)
    }
    
    func scheduleAutoDownloadAudio(messageID: String) async {
        guard process == .mainApp, lease.isActive else {
            return
        }
        enqueue(
            AttachmentID(transcriptID: nil, messageID: messageID),
            priority: .automatic,
            recoverJobID: nil,
            consumer: nil,
        )
    }
    
    package func retryAttachmentUpload(
        messageID: String,
    ) async throws(MessagingEngineError) {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard !messageID.isEmpty else {
            throw .invalidMessage("Message ID must not be empty")
        }
        do {
            guard let message = try await userStore.messages.fetch(id: messageID),
                  message.userID == account.userID,
                  message.category != MessageCategory.messageRecall.rawValue,
                  MessageCategory.isMediaCategory(message.category) || message.category.hasSuffix("_TRANSCRIPT")
            else {
                throw MessagingEngineError.invalidMessage("Message is not eligible for attachment upload")
            }
            let isTranscript = message.category.hasSuffix("_TRANSCRIPT")
            let uploadJob = Job.makeUploadAttachmentJob(
                messageID: message.messageID,
                isTranscript: isTranscript,
            )
            guard let retry = try await userStore.retryAttachmentUpload(message: message, job: uploadJob) else {
                return
            }
            uploadRetries.removeValue(forKey: retry.jobID)
            if retry.statusChanged {
                await eventBus.emit(
                    .messageMediaStatusUpdated(
                        messageID: message.messageID,
                        conversationID: message.conversationID,
                        mediaStatus: .pending,
                        mediaURL: message.mediaURL,
                    ),
                )
            }
            signalUploadWake()
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    package func cancelAttachmentTransfer(
        transcriptID: String?,
        messageID: String,
    ) async {
        guard !messageID.isEmpty else {
            return
        }
        let key = AttachmentID(transcriptID: transcriptID, messageID: messageID)
        downloads.finish(key, result: .failure(CancellationError()))
        transfers.finish(key, state: .cancelled)
        if let downloadTask = activeDownloads[key] {
            userCancelledDownloads.insert(key)
            downloadTask.cancel()
        }
        if transcriptID == nil {
            if let uploadTask = activeUploads[messageID] {
                userCancelledUploads.insert(messageID)
                uploadTask.cancel()
            }
        }
        guard lease.isActive else {
            return
        }
        do {
            if let transcriptID {
                let updated = try await userStore.transcriptMessages.updateMediaStatusIfEligible(
                    transcriptID: transcriptID,
                    messageID: messageID,
                    mediaStatus: MediaStatus.canceled.rawValue,
                )
                if updated {
                    await eventBus.emit(
                        .transcriptMediaStatusUpdated(
                            transcriptID: transcriptID,
                            messageID: messageID,
                            mediaStatus: .canceled,
                            mediaURL: nil,
                        ),
                    )
                }
            } else if let message = try await userStore.cancelAttachmentTransfer(
                messageID: messageID,
                uploadJobID: nil,
            ) {
                await eventBus.emit(
                    .messageMediaStatusUpdated(
                        messageID: messageID,
                        conversationID: message.conversationID,
                        mediaStatus: .canceled,
                        mediaURL: message.mediaURL,
                    ),
                )
            }
        } catch {
            if !MessagingEngineError.isLifecycleInterruption(error) {
                logger.warning(
                    category: "AttachmentTransferPipeline",
                    message: "Failed to persist cancelled attachment status",
                    metadata: [
                        "messageID": messageID,
                        "error": "\(error)",
                    ],
                )
            }
        }
    }
    
    func cancelTransfersAndRemoveFiles(
        for message: Message,
        transcriptChildIDs: [String],
    ) async {
        let messageID = message.messageID
        if let uploadTask = activeUploads[messageID] {
            userCancelledUploads.insert(messageID)
            uploadTask.cancel()
        }
        
        let rootKey = AttachmentID(transcriptID: nil, messageID: messageID)
        downloads.finish(rootKey, result: .failure(CancellationError()))
        transfers.finish(rootKey, state: .cancelled)
        if let downloadTask = activeDownloads[rootKey] {
            userCancelledDownloads.insert(rootKey)
            downloadTask.cancel()
        }
        
        if message.category.hasSuffix("_TRANSCRIPT") {
            for childID in transcriptChildIDs {
                let childKey = AttachmentID(transcriptID: messageID, messageID: childID)
                transfers.finish(childKey, state: .cancelled)
                if let childTask = activeDownloads[childKey] {
                    userCancelledDownloads.insert(childKey)
                    childTask.cancel()
                }
            }
            downloads.cancelTranscript(messageID)
            transfers.cancelTranscript(messageID)
            for (key, task) in activeDownloads where key.transcriptID == messageID {
                userCancelledDownloads.insert(key)
                task.cancel()
            }
        }
        
        if lease.isActive {
            RecalledAttachment.remove(for: message, userStore: userStore, logger: logger)
        }
    }
    
    private func markPending(_ key: AttachmentID) async throws(MessagingEngineError) {
        guard lease.isActive, isRunning else {
            throw .lifecycleInterrupted
        }
        let messageID = key.messageID
        let transcriptID = key.transcriptID
        guard !messageID.isEmpty else {
            throw .invalidMessage("Message ID must not be empty")
        }
        do {
            if let transcriptID {
                let updated = try await userStore.transcriptMessages.updateMediaStatusIfEligible(
                    transcriptID: transcriptID,
                    messageID: messageID,
                    mediaStatus: MediaStatus.pending.rawValue,
                )
                if updated {
                    await eventBus.emit(
                        .transcriptMediaStatusUpdated(
                            transcriptID: transcriptID,
                            messageID: messageID,
                            mediaStatus: .pending,
                            mediaURL: nil,
                        ),
                    )
                }
            } else if let message = try await userStore.messages.fetch(id: messageID) {
                let updated = try await userStore.messages.updateMediaStatusIfEligible(
                    id: messageID,
                    mediaStatus: MediaStatus.pending.rawValue,
                )
                if updated {
                    await eventBus.emit(
                        .messageMediaStatusUpdated(
                            messageID: messageID,
                            conversationID: message.conversationID,
                            mediaStatus: .pending,
                            mediaURL: message.mediaURL,
                        ),
                    )
                }
            }
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    private func enqueue(
        _ key: AttachmentID,
        priority: AttachmentPriority,
        recoverJobID: String?,
        consumer: AttachmentDownloadQueue.Consumer?,
    ) {
        if !downloads.contains(key) {
            transfers.update(key, state: .queued)
        }
        downloads.enqueue(key, priority: priority, recoverJobID: recoverJobID, consumer: consumer)
        startPendingDownloads()
    }
    
    private func release(_ id: UUID, for key: AttachmentID) {
        guard downloads.release(id, for: key) else {
            return
        }
        // Losing the last visible consumer must not persist an explicit user cancellation.
        activeDownloads[key]?.cancel()
        transfers.finish(key, state: .idle)
    }
    
    private func startPendingDownloads() {
        while isRunning, lease.isActive, activeDownloads.count < Self.maxConcurrentDownloads,
              let entry = downloads.next(excluding: Set(activeDownloads.keys)) {
            let key = entry.key
            transfers.update(key, state: .downloading(progress: 0))
            activeDownloads[key] = Task {
                let result = await executeDownload(entry)
                activeDownloads.removeValue(forKey: key)
                userCancelledDownloads.remove(key)
                // A cancelled request may already have a new consumer waiting for the same file.
                if !Task.isCancelled {
                    downloads.finish(key, result: result)
                    switch result {
                    case let .success(url):
                        transfers.finish(key, state: .completed(url))
                    case .failure(is CancellationError):
                        transfers.finish(key, state: .cancelled)
                    case .failure(AttachmentTransferError.notFound):
                        transfers.finish(key, state: .expired)
                    case let .failure(error):
                        transfers.finish(key, state: .failed(.map(error)))
                    }
                }
                startPendingDownloads()
                signalRecoveryWake()
            }
        }
    }
    
    private func runUploadQueueLoop() async {
        while isRunning && !Task.isCancelled {
            guard lease.isActive else {
                return
            }
            do {
                let jobs = try await userStore.jobs.fetchNext(
                    actions: [
                        Job.Action.uploadAttachment.rawValue,
                        Job.Action.uploadTranscriptAttachment.rawValue,
                    ],
                    limit: 32,
                )
                guard isRunning && !Task.isCancelled else {
                    return
                }
                guard !jobs.isEmpty else {
                    uploadRetries.removeAll()
                    await waitForUploadWake()
                    continue
                }
                let now = ContinuousClock.now
                var earliestRetry: ContinuousClock.Instant?
                var launchedAny = false
                for job in jobs {
                    guard activeUploads.count < Self.maxConcurrentUploads else {
                        break
                    }
                    let messageKey = job.messageID ?? job.jobID
                    if activeUploads[messageKey] != nil {
                        continue
                    }
                    if let retry = uploadRetries[job.jobID], retry.after > now {
                        if earliestRetry == nil || retry.after < earliestRetry! {
                            earliestRetry = retry.after
                        }
                        continue
                    }
                    launchedAny = true
                    startUploadTask(job)
                }
                if launchedAny {
                    await waitForUploadWake()
                } else if let earliestRetry {
                    let wait = ContinuousClock.now.duration(to: earliestRetry)
                    if wait > .zero {
                        await waitForUploadWakeOrTimeout(wait)
                    }
                } else {
                    await waitForUploadWake()
                }
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    return
                }
                logger.warning(
                    category: "AttachmentTransferPipeline",
                    message: "Failed to poll attachment upload jobs",
                    metadata: ["error": "\(error)"],
                )
                await waitForUploadWakeOrTimeout(Self.baseRetryDelay)
            }
        }
    }
    
    @discardableResult
    private func startUploadTask(_ job: Job) -> Task<Void, Never> {
        let messageKey = job.messageID ?? job.jobID
        let key = AttachmentID(transcriptID: nil, messageID: messageKey)
        transfers.update(key, state: .uploading(progress: 0))
        let task = Task {
            await executeUploadJob(job)
            if transfers.state(for: key) != nil {
                transfers.finish(key, state: uploadRetries[job.jobID] == nil ? .cancelled : .queued)
            }
            activeUploads.removeValue(forKey: messageKey)
            userCancelledUploads.remove(messageKey)
            signalUploadWake()
        }
        activeUploads[messageKey] = task
        return task
    }
    
    private func runRecoveryQueueLoop() async {
        await scanMissingDownloadedMediaIfNeeded()
        while isRunning && !Task.isCancelled {
            guard lease.isActive else {
                return
            }
            guard networkMonitor.currentStatus?.isWiFiOrEthernet == true else {
                await waitForRecoveryWake()
                continue
            }
            do {
                let jobs = try await userStore.jobs.fetchNext(
                    actions: [Job.Action.recoverAttachment.rawValue],
                    limit: Self.recoveryBatchSize * 2,
                )
                guard !jobs.isEmpty else {
                    recoveryRetries.removeAll()
                    await waitForRecoveryWake()
                    continue
                }
                let now = ContinuousClock.now
                var earliestRetry: ContinuousClock.Instant?
                var removedObsoleteJob = false
                for job in jobs {
                    guard activeDownloads.count < Self.maxConcurrentDownloads else {
                        break
                    }
                    guard let messageID = job.messageID, !messageID.isEmpty else {
                        try await userStore.jobs.delete(id: job.jobID)
                        removedObsoleteJob = true
                        continue
                    }
                    let key = AttachmentID(transcriptID: nil, messageID: messageID)
                    if activeDownloads[key] != nil || downloads.contains(key) {
                        continue
                    }
                    if let retry = recoveryRetries[job.jobID], retry.after > now {
                        if earliestRetry == nil || retry.after < earliestRetry! {
                            earliestRetry = retry.after
                        }
                        continue
                    }
                    guard let message = try await userStore.messages.fetch(id: messageID),
                          MessageCategory.isMediaCategory(message.category)
                    else {
                        try await userStore.jobs.delete(id: job.jobID)
                        removedObsoleteJob = true
                        continue
                    }
                    guard isRunning, lease.isActive, !downloads.contains(key) else {
                        continue
                    }
                    enqueue(key, priority: .recovery, recoverJobID: job.jobID, consumer: nil)
                }
                if removedObsoleteJob {
                    continue
                }
                if let earliestRetry {
                    let wait = ContinuousClock.now.duration(to: earliestRetry)
                    if wait > .zero {
                        await waitForRecoveryWakeOrTimeout(wait)
                    }
                } else {
                    await waitForRecoveryWake()
                }
            } catch {
                if MessagingEngineError.isLifecycleInterruption(error) {
                    return
                }
                logger.warning(
                    category: "AttachmentTransferPipeline",
                    message: "Failed to poll attachment recovery jobs",
                    metadata: ["error": "\(error)"],
                )
                await waitForRecoveryWakeOrTimeout(Self.baseRetryDelay)
            }
        }
    }
    
    private func scanMissingDownloadedMediaIfNeeded() async {
        guard userDefaults.user[.hasRecoverMedia] else {
            return
        }
        let fileManager = FileManager.default
        let pageSize = 100
        do {
            for directory in AttachmentStorageDirectory.allCases {
                let categories = MessageCategory.allMediaCategoryRawValues.filter {
                    $0.hasSuffix(directory.messageCategorySuffix)
                }
                var offset = 0
                while !Task.isCancelled && lease.isActive {
                    let entries = try await userStore.messages.fetchDownloadedMedia(
                        categories: categories,
                        offset: offset,
                        limit: pageSize,
                    )
                    var missingMessageIDs: [String] = []
                    for entry in entries {
                        guard let fileURL = storageLocation.fileURL(
                            for: directory,
                            filename: entry.mediaURL,
                        ) else {
                            continue
                        }
                        let exists = fileManager.fileExists(atPath: fileURL.path)
                        let fileSize = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                        if !exists || fileSize <= 0 {
                            missingMessageIDs.append(entry.messageID)
                        }
                    }
                    try await userStore.jobs.enqueueAttachmentRecovery(messageIDs: missingMessageIDs)
                    if entries.count < pageSize {
                        break
                    }
                    offset += pageSize
                }
            }
            if !Task.isCancelled && lease.isActive {
                userDefaults.user[.hasRecoverMedia] = false
            }
        } catch {
            if !MessagingEngineError.isLifecycleInterruption(error) {
                logger.warning(
                    category: "AttachmentTransferPipeline",
                    message: "Failed scanning missing downloaded media",
                    metadata: ["error": "\(error)"],
                )
            }
        }
    }
    
    private func executeUploadJob(_ job: Job) async {
        guard let messageID = job.messageID, !messageID.isEmpty else {
            try? await userStore.jobs.delete(id: job.jobID)
            return
        }
        if job.action == Job.Action.uploadTranscriptAttachment.rawValue {
            await executeTranscriptUploadJob(job, messageID: messageID)
        } else {
            await executeSingleAttachmentUploadJob(job, messageID: messageID)
        }
    }
    
    private func executeSingleAttachmentUploadJob(
        _ job: Job,
        messageID: String,
    ) async {
        do {
            guard var message = try await userStore.messages.fetch(id: messageID),
                  message.userID == account.userID,
                  message.category != MessageCategory.messageRecall.rawValue,
                  let directory = AttachmentStorageDirectory(messageCategory: message.category)
            else {
                try await userStore.jobs.delete(id: job.jobID)
                uploadRetries.removeValue(forKey: job.jobID)
                return
            }
            
            let needsEncryption = message.category.hasPrefix("SIGNAL_") || message.category.hasPrefix("ENCRYPTED_")
            let isMetadataReady = !needsEncryption
                || (message.mediaKey?.isEmpty == false && message.mediaDigest?.isEmpty == false)
            if isMetadataReady,
               let content = message.content,
               !content.isEmpty,
               let extra = AttachmentExtra.decode(from: content),
               UUID(uuidString: extra.attachmentID) != nil,
               let createdAt = extra.createdAt,
               !createdAt.isEmpty,
               let createdDate = Self.parseISO8601Date(createdAt),
               abs(createdDate.timeIntervalSinceNow) < Self.attachmentReuseWindowSeconds
            {
                try await finalizeSingleAttachmentUpload(
                    job: job,
                    message: message,
                    attachmentID: extra.attachmentID,
                    mediaKey: message.mediaKey,
                    mediaDigest: message.mediaDigest,
                    createdAt: createdAt,
                )
                uploadRetries.removeValue(forKey: job.jobID)
                return
            }
            
            guard let initialMediaURL = message.mediaURL, !initialMediaURL.isEmpty else {
                try await failPermanentUpload(job: job, messageID: messageID)
                return
            }
            
            if message.category.hasSuffix("_IMAGE"),
               initialMediaURL.hasPrefix("http"),
               let remoteURL = URL(string: initialMediaURL)
            {
                let localFilename = "\(message.messageID).gif"
                guard let destinationURL = storageLocation.fileURL(for: .photos, filename: localFilename) else {
                    try await failPermanentUpload(job: job, messageID: messageID)
                    return
                }
                try await httpClient.downloadFile(
                    from: remoteURL,
                    to: destinationURL,
                    onProgress: { _ in },
                )
                let fileSize = Int64((try? destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                guard fileSize > 0 else {
                    try? FileManager.default.removeItem(at: destinationURL)
                    try await failPermanentUpload(job: job, messageID: messageID)
                    return
                }
                try await userStore.messages.updateRemoteImageMetadata(
                    id: message.messageID,
                    mediaURL: localFilename,
                    mediaSize: fileSize,
                    thumbImage: nil,
                )
                message.mediaURL = localFilename
                message.mediaSize = fileSize
            }
            
            guard let filename = message.mediaURL,
                  let fileURL = storageLocation.fileURL(for: directory, filename: filename),
                  FileManager.default.fileExists(atPath: fileURL.path)
            else {
                try await failPermanentUpload(job: job, messageID: messageID)
                return
            }
            
            let attachmentResponse = try await httpClient.attachments()
            guard let rawUploadURL = attachmentResponse.uploadURL,
                  !rawUploadURL.isEmpty,
                  let uploadURL = URL(string: rawUploadURL)
            else {
                deferUploadRetry(jobID: job.jobID)
                return
            }
            
            let uploaded = try await uploader.upload(
                at: fileURL,
                to: uploadURL,
                encrypted: needsEncryption,
                transcriptID: nil,
                messageID: message.messageID,
                conversationID: message.conversationID,
            )
            
            try await finalizeSingleAttachmentUpload(
                job: job,
                message: message,
                attachmentID: attachmentResponse.attachmentID,
                mediaKey: uploaded.key,
                mediaDigest: uploaded.digest,
                createdAt: attachmentResponse.createdAt,
            )
            uploadRetries.removeValue(forKey: job.jobID)
        } catch {
            await handleUploadError(error, job: job, messageID: messageID)
        }
    }
    
    private func finalizeSingleAttachmentUpload(
        job: Job,
        message: Message,
        attachmentID: String,
        mediaKey: Data?,
        mediaDigest: Data?,
        createdAt: String,
    ) async throws {
        let transferData = TransferAttachmentData(
            key: mediaKey,
            digest: mediaDigest,
            attachmentID: attachmentID,
            mimeType: message.mediaMimeType ?? "",
            width: message.mediaWidth,
            height: message.mediaHeight,
            size: message.mediaSize ?? 0,
            thumbnail: message.thumbImage,
            name: message.name,
            duration: message.mediaDuration,
            waveform: message.mediaWaveform,
            caption: message.caption,
            createdAt: createdAt,
            isShareable: true,
        )
        let encodedContent = try JSONEncoder.default.encode(transferData).base64EncodedString()
        let sendJob = try Job.makeOutgoingMessageJob(
            messageID: message.messageID,
            conversationID: message.conversationID,
            category: message.category,
            data: encodedContent,
            botRecipientID: nil,
            quoteMessageID: message.quoteMessageID,
            silentNotification: false,
            expireIn: 0,
        )
        let committed = try await userStore.saveUploadedAttachmentAndEnqueueSendJob(
            messageID: message.messageID,
            content: encodedContent,
            mediaKey: mediaKey,
            mediaDigest: mediaDigest,
            mediaStatus: MediaStatus.done.rawValue,
            sendJob: sendJob,
            uploadJobIDToDelete: job.jobID,
        )
        if committed {
            if let directory = AttachmentStorageDirectory(messageCategory: message.category),
               let name = message.mediaURL,
               let url = storageLocation.fileURL(for: directory, filename: name) {
                let key = AttachmentID(transcriptID: nil, messageID: message.messageID)
                transfers.finish(key, state: .completed(url))
            }
            await eventBus.emit(
                .messageMediaStatusUpdated(
                    messageID: message.messageID,
                    conversationID: message.conversationID,
                    mediaStatus: .done,
                    mediaURL: message.mediaURL,
                ),
            )
            await jobScheduler.wakeOutgoingAfterAttachmentUpload()
        }
    }
    
    private func executeTranscriptUploadJob(
        _ job: Job,
        messageID: String,
    ) async {
        do {
            guard let message = try await userStore.messages.fetch(id: messageID),
                  message.userID == account.userID,
                  message.category != MessageCategory.messageRecall.rawValue,
                  message.category.hasSuffix("_TRANSCRIPT")
            else {
                try await userStore.jobs.delete(id: job.jobID)
                uploadRetries.removeValue(forKey: job.jobID)
                return
            }
            var children = try await userStore.transcriptMessages.fetch(transcriptID: messageID)
            guard !children.isEmpty else {
                try await userStore.jobs.delete(id: job.jobID)
                uploadRetries.removeValue(forKey: job.jobID)
                return
            }
            
            let isPlainTranscript = message.category.hasPrefix("PLAIN_")
            var childrenToUpload: [(index: Int, child: TranscriptMessage, fileURL: URL)] = []
            
            for index in children.indices {
                let child = children[index]
                guard MessageCategory.isMediaCategory(child.category) else {
                    continue
                }
                let keyDigestReady = isPlainTranscript
                    || (child.mediaKey?.isEmpty == false && child.mediaDigest?.isEmpty == false)
                if let content = child.content,
                   UUID(uuidString: content) != nil,
                   keyDigestReady,
                   child.mediaStatus == MediaStatus.done.rawValue,
                   let createdAt = child.mediaCreatedAt,
                   let createdDate = Self.parseISO8601Date(createdAt),
                   abs(createdDate.timeIntervalSinceNow) < Self.attachmentReuseWindowSeconds
                {
                    continue
                } else if let content = child.content,
                          keyDigestReady,
                          let extra = AttachmentExtra.decode(from: content),
                          UUID(uuidString: extra.attachmentID) != nil,
                          let createdAt = extra.createdAt,
                          let createdDate = Self.parseISO8601Date(createdAt),
                          abs(createdDate.timeIntervalSinceNow) < Self.attachmentReuseWindowSeconds
                {
                    children[index].content = extra.attachmentID
                    continue
                } else if let mediaURL = child.mediaURL,
                          let fileURL = storageLocation.transcriptFileURL(
                              transcriptID: messageID,
                              filename: mediaURL,
                          ),
                          FileManager.default.fileExists(atPath: fileURL.path)
                {
                    childrenToUpload.append((index: index, child: child, fileURL: fileURL))
                } else {
                    children[index].content = nil
                    try await userStore.transcriptMessages.clearMediaContent(
                        transcriptID: messageID,
                        messageID: child.messageID,
                    )
                }
            }
            
            if !childrenToUpload.isEmpty {
                let uploadedResults = try await uploadTranscriptChildren(
                    transcriptID: messageID,
                    conversationID: message.conversationID,
                    isPlainTranscript: isPlainTranscript,
                    items: childrenToUpload,
                )
                for result in uploadedResults {
                    children[result.index].content = result.attachmentID
                    children[result.index].mediaKey = result.mediaKey
                    children[result.index].mediaDigest = result.mediaDigest
                    children[result.index].mediaCreatedAt = result.createdAt
                    children[result.index].mediaStatus = MediaStatus.done.rawValue
                }
            }
            
            var wireChildren = children
            for index in wireChildren.indices {
                wireChildren[index].mediaURL = nil
                wireChildren[index].mediaStatus = nil
            }
            let wireData = try JSONEncoder.default.encode(wireChildren)
            guard let wireContent = String(data: wireData, encoding: .utf8) else {
                throw MessagingEngineError.encodingFailed
            }
            let sendJob = try Job.makeOutgoingMessageJob(
                messageID: message.messageID,
                conversationID: message.conversationID,
                category: message.category,
                data: wireContent,
                botRecipientID: nil,
                quoteMessageID: message.quoteMessageID,
                silentNotification: false,
                expireIn: 0,
            )
            let committed = try await userStore.saveUploadedTranscriptAndEnqueueSendJob(
                messageID: message.messageID,
                mediaStatus: MediaStatus.done.rawValue,
                sendJob: sendJob,
                uploadJobIDToDelete: job.jobID,
            )
            uploadRetries.removeValue(forKey: job.jobID)
            if committed {
                let key = AttachmentID(transcriptID: nil, messageID: message.messageID)
                transfers.finish(key, state: .idle)
                await eventBus.emit(
                    .messageMediaStatusUpdated(
                        messageID: message.messageID,
                        conversationID: message.conversationID,
                        mediaStatus: .done,
                        mediaURL: nil,
                    ),
                )
                await jobScheduler.wakeOutgoingAfterAttachmentUpload()
            }
        } catch {
            await handleUploadError(error, job: job, messageID: messageID)
        }
    }
    
    private struct TranscriptChildUploadResult: Sendable {
        let index: Int
        let attachmentID: String
        let mediaKey: Data?
        let mediaDigest: Data?
        let createdAt: String
    }
    
    private func uploadTranscriptChildren(
        transcriptID: String,
        conversationID: String,
        isPlainTranscript: Bool,
        items: [(index: Int, child: TranscriptMessage, fileURL: URL)],
    ) async throws -> [TranscriptChildUploadResult] {
        let httpClient = self.httpClient
        let userStore = self.userStore
        let uploader = self.uploader
        let transfers = self.transfers
        return try await withThrowingTaskGroup(of: TranscriptChildUploadResult.self) { group in
            var nextIndex = 0
            var results: [TranscriptChildUploadResult] = []
            results.reserveCapacity(items.count)
            
            func scheduleNext() {
                guard nextIndex < items.count else {
                    return
                }
                let item = items[nextIndex]
                nextIndex += 1
                group.addTask {
                    try Task.checkCancellation()
                    let attachmentResponse = try await httpClient.attachments()
                    guard let rawUploadURL = attachmentResponse.uploadURL,
                          !rawUploadURL.isEmpty,
                          let uploadURL = URL(string: rawUploadURL)
                    else {
                        throw AttachmentTransferError.invalidURL
                    }
                    let key = AttachmentID(transcriptID: transcriptID, messageID: item.child.messageID)
                    transfers.update(key, state: .uploading(progress: 0))
                    defer {
                        if transfers.state(for: key) != nil {
                            transfers.finish(key, state: .idle)
                        }
                    }
                    let uploaded = try await uploader.upload(
                        at: item.fileURL,
                        to: uploadURL,
                        encrypted: !isPlainTranscript,
                        transcriptID: transcriptID,
                        messageID: item.child.messageID,
                        conversationID: conversationID,
                    )
                    try await userStore.transcriptMessages.saveUploadedChild(
                        transcriptID: transcriptID,
                        messageID: item.child.messageID,
                        content: attachmentResponse.attachmentID,
                        mediaKey: uploaded.key,
                        mediaDigest: uploaded.digest,
                        mediaStatus: MediaStatus.done.rawValue,
                        mediaCreatedAt: attachmentResponse.createdAt,
                    )
                    transfers.finish(key, state: .completed(item.fileURL))
                    return TranscriptChildUploadResult(
                        index: item.index,
                        attachmentID: attachmentResponse.attachmentID,
                        mediaKey: uploaded.key,
                        mediaDigest: uploaded.digest,
                        createdAt: attachmentResponse.createdAt,
                    )
                }
            }
            
            let initialCount = min(Self.maxConcurrentTranscriptChildUploads, items.count)
            for _ in 0..<initialCount {
                scheduleNext()
            }
            while let result = try await group.next() {
                results.append(result)
                scheduleNext()
            }
            return results
        }
    }
    
    private func handleUploadError(
        _ error: any Error,
        job: Job,
        messageID: String,
    ) async {
        if userCancelledUploads.contains(messageID) {
            return
        }
        if MessagingEngineError.isLifecycleInterruption(error) || !lease.isActive {
            return
        }
        if case AttachmentTransferError.cancelled = error, Task.isCancelled {
            return
        }
        if MessagingEngineError.isPermanentHTTPRejection(error) {
            try? await failPermanentUpload(job: job, messageID: messageID)
            return
        }
        if case AttachmentTransferError.fileIOFailed = error {
            try? await failPermanentUpload(job: job, messageID: messageID)
            return
        }
        logger.warning(
            category: "AttachmentTransferPipeline",
            message: "Attachment upload failed; scheduling retry",
            metadata: [
                "jobID": job.jobID,
                "messageID": messageID,
                "error": "\(error)",
            ],
        )
        deferUploadRetry(jobID: job.jobID)
    }
    
    private func failPermanentUpload(
        job: Job,
        messageID: String,
    ) async throws {
        uploadRetries.removeValue(forKey: job.jobID)
        if let message = try await userStore.cancelAttachmentTransfer(
            messageID: messageID,
            uploadJobID: job.jobID,
        ) {
            await eventBus.emit(
                .messageMediaStatusUpdated(
                    messageID: message.messageID,
                    conversationID: message.conversationID,
                    mediaStatus: .canceled,
                    mediaURL: message.mediaURL,
                ),
            )
        }
    }
    
    private func deferUploadRetry(jobID: String) {
        let previous = uploadRetries[jobID]?.delay
        let delay = min(previous.map { $0 * 2 } ?? Self.baseRetryDelay, Self.maxRetryDelay)
        uploadRetries[jobID] = (.now.advanced(by: delay), delay)
    }
    
    private func deferRecoveryRetry(jobID: String) {
        let previous = recoveryRetries[jobID]?.delay
        let delay = min(previous.map { $0 * 2 } ?? Self.baseRetryDelay, Self.maxRetryDelay)
        recoveryRetries[jobID] = (.now.advanced(by: delay), delay)
    }
    
    private func executeDownload(_ entry: AttachmentDownloadQueue.Request) async -> Result<URL, any Error> {
        let key = entry.key
        let isRecover = entry.recoverJobID != nil
        var attempt = 0
        var retryDelay = Self.baseRetryDelay
        
        while !Task.isCancelled && lease.isActive {
            guard !userCancelledDownloads.contains(key) else {
                return .failure(CancellationError())
            }
            do {
                guard let owner = try await loadDownloadOwner(key: key, includeCompleted: true) else {
                    if let recoverJobID = entry.recoverJobID {
                        try? await userStore.jobs.delete(id: recoverJobID)
                        recoveryRetries.removeValue(forKey: recoverJobID)
                    }
                    return .failure(MessagingEngineError.invalidMessage(key.messageID))
                }
                try Task.checkCancellation()
                if !isRecover {
                    switch owner.mediaStatus.flatMap(MediaStatus.init(rawValue:)) {
                    case .done, .read:
                        guard let name = owner.mediaURL, let url = resolvedDownloadURL(for: owner, filename: name),
                              FileManager.default.fileExists(atPath: url.path) else {
                            return .failure(AttachmentTransferError.fileIOFailed("Missing local attachment"))
                        }
                        return .success(url)
                    case .canceled:
                        return .failure(CancellationError())
                    case .expired:
                        return .failure(AttachmentTransferError.notFound)
                    case .pending, nil:
                        break
                    }
                }
                guard let attachmentID = owner.attachmentID, UUID(uuidString: attachmentID) != nil else {
                    logger.warning(
                        category: "AttachmentTransferPipeline",
                        message: "Cannot download attachment without valid attachment ID",
                        metadata: [
                            "messageID": key.messageID,
                            "category": owner.category,
                        ],
                    )
                    await markDownloadStatus(owner: owner, status: .canceled)
                    if let recoverJobID = entry.recoverJobID {
                        try? await userStore.jobs.delete(id: recoverJobID)
                        recoveryRetries.removeValue(forKey: recoverJobID)
                    }
                    return .failure(AttachmentTransferError.invalidURL)
                }
                
                let fileName = Self.resolvedDownloadFilename(for: owner)
                guard let destinationURL = resolvedDownloadURL(for: owner, filename: fileName) else {
                    await markDownloadStatus(owner: owner, status: .canceled)
                    if let recoverJobID = entry.recoverJobID {
                        try? await userStore.jobs.delete(id: recoverJobID)
                    }
                    return .failure(AttachmentTransferError.invalidURL)
                }
                try FileManager.default.createDirectory(
                    at: destinationURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true,
                )
                
                let attachmentResponse: AttachmentResponse
                do {
                    attachmentResponse = try await httpClient.attachments(id: attachmentID)
                } catch HTTPClient.HTTPClientError.response(let apiError) where apiError.code == APIResponseError.notFound.code {
                    await markDownloadStatus(owner: owner, status: .expired)
                    if let recoverJobID = entry.recoverJobID {
                        try? await userStore.jobs.delete(id: recoverJobID)
                        recoveryRetries.removeValue(forKey: recoverJobID)
                    }
                    return .failure(AttachmentTransferError.notFound)
                }
                guard let rawViewURL = attachmentResponse.viewURL,
                      !rawViewURL.isEmpty,
                      let viewURL = URL(string: rawViewURL)
                else {
                    await markDownloadStatus(owner: owner, status: .canceled)
                    if let recoverJobID = entry.recoverJobID {
                        try? await userStore.jobs.delete(id: recoverJobID)
                    }
                    return .failure(AttachmentTransferError.invalidURL)
                }
                
                let progressTracker = AttachmentProgressReporter(
                    transcriptID: owner.transcriptID,
                    messageID: owner.messageID,
                    conversationID: owner.conversationID,
                    direction: .download,
                    transfers: transfers,
                    eventBus: eventBus,
                )
                do {
                    try await downloader.download(
                        from: viewURL,
                        to: destinationURL,
                        mediaKey: owner.mediaKey,
                        mediaDigest: owner.mediaDigest,
                        onProgress: progressTracker.report,
                    )
                } catch AttachmentTransferError.notFound {
                    try? FileManager.default.removeItem(at: destinationURL)
                    await markDownloadStatus(owner: owner, status: .expired)
                    if let recoverJobID = entry.recoverJobID {
                        try? await userStore.jobs.delete(id: recoverJobID)
                        recoveryRetries.removeValue(forKey: recoverJobID)
                    }
                    return .failure(AttachmentTransferError.notFound)
                } catch AttachmentTransferError.streamFailed(let description) {
                    try? FileManager.default.removeItem(at: destinationURL)
                    await markDownloadStatus(owner: owner, status: .canceled)
                    if let recoverJobID = entry.recoverJobID {
                        try? await userStore.jobs.delete(id: recoverJobID)
                        recoveryRetries.removeValue(forKey: recoverJobID)
                    }
                    return .failure(AttachmentTransferError.streamFailed(description))
                }
                
                if owner.category.hasSuffix("_VIDEO") {
                    let thumbnailURL: URL?
                    if let transcriptID = owner.transcriptID {
                        thumbnailURL = storageLocation.transcriptVideoThumbnailURL(
                            transcriptID: transcriptID,
                            videoFilename: fileName,
                        )
                    } else {
                        thumbnailURL = storageLocation.videoThumbnailURL(videoFilename: fileName)
                    }
                    if let thumbnailURL {
                        await VideoThumbnailGenerator.generateJPEGThumbnail(
                            forVideoAt: destinationURL,
                            savingTo: thumbnailURL,
                        )
                    }
                }
                
                try Task.checkCancellation()
                guard lease.isActive, !userCancelledDownloads.contains(key) else {
                    try? FileManager.default.removeItem(at: destinationURL)
                    return .failure(MessagingEngineError.lifecycleInterrupted)
                }
                
                guard try await persistCompletedDownload(
                    owner: owner,
                    fileName: fileName,
                    destinationURL: destinationURL,
                    response: attachmentResponse,
                ) else {
                    return .failure(CancellationError())
                }
                if let recoverJobID = entry.recoverJobID {
                    try await userStore.jobs.delete(id: recoverJobID)
                    recoveryRetries.removeValue(forKey: recoverJobID)
                }
                return .success(destinationURL)
            } catch {
                if userCancelledDownloads.contains(key) {
                    return .failure(CancellationError())
                }
                if MessagingEngineError.isLifecycleInterruption(error) || !lease.isActive {
                    return .failure(MessagingEngineError.lifecycleInterrupted)
                }
                if case AttachmentTransferError.cancelled = error, Task.isCancelled {
                    return .failure(CancellationError())
                }
                if MessagingEngineError.isPermanentHTTPRejection(error) {
                    if let owner = try? await loadDownloadOwner(key: key, includeCompleted: isRecover) {
                        await markDownloadStatus(owner: owner, status: .canceled)
                    }
                    if let recoverJobID = entry.recoverJobID {
                        try? await userStore.jobs.delete(id: recoverJobID)
                        recoveryRetries.removeValue(forKey: recoverJobID)
                    }
                    return .failure(error)
                }
                if let recoverJobID = entry.recoverJobID {
                    deferRecoveryRetry(jobID: recoverJobID)
                    return .failure(error)
                }
                if Self.isConnectionFailure(error) {
                    // Never give up because of the network, otherwise the user has to restart each download manually.
                    do {
                        try await Task.sleep(for: retryDelay)
                        while networkMonitor.currentStatus?.isAvailable == false {
                            try await Task.sleep(for: Self.networkPollInterval)
                        }
                    } catch {
                        return .failure(CancellationError())
                    }
                    retryDelay = min(retryDelay * 2, Self.maxRetryDelay)
                    continue
                }
                attempt += 1
                if attempt >= Self.maxOnDemandDownloadAttempts {
                    if let owner = try? await loadDownloadOwner(key: key, includeCompleted: false) {
                        await markDownloadStatus(owner: owner, status: .canceled)
                    }
                    return .failure(error)
                }
                logger.warning(
                    category: "AttachmentTransferPipeline",
                    message: "Attachment download failed; retrying",
                    metadata: [
                        "messageID": key.messageID,
                        "attempt": "\(attempt)",
                        "error": "\(error)",
                    ],
                )
                do {
                    try await Task.sleep(for: retryDelay)
                } catch {
                    return .failure(CancellationError())
                }
                retryDelay = min(retryDelay * 2, Self.maxRetryDelay)
            }
        }
        return .failure(MessagingEngineError.lifecycleInterrupted)
    }
    
    private func loadDownloadOwner(
        key: AttachmentID,
        includeCompleted: Bool,
    ) async throws -> AttachmentOwner? {
        if let transcriptID = key.transcriptID {
            guard let child = try await userStore.transcriptMessages.fetch(
                transcriptID: transcriptID,
                messageID: key.messageID,
            ),
                MessageCategory.isMediaCategory(child.category)
            else {
                return nil
            }
            let alreadyDone = child.mediaURL != nil
                && (child.mediaStatus == MediaStatus.done.rawValue || child.mediaStatus == MediaStatus.read.rawValue)
            if alreadyDone && !includeCompleted {
                return nil
            }
            return AttachmentOwner(
                transcriptID: transcriptID,
                messageID: child.messageID,
                conversationID: nil,
                category: child.category,
                content: child.content,
                mediaName: child.mediaName,
                mediaURL: child.mediaURL,
                mediaMimeType: child.mediaMimeType,
                mediaKey: child.mediaKey,
                mediaDigest: child.mediaDigest,
                mediaStatus: child.mediaStatus,
            )
        } else {
            guard let message = try await userStore.messages.fetch(id: key.messageID),
                  message.category != MessageCategory.messageRecall.rawValue,
                  MessageCategory.isMediaCategory(message.category)
            else {
                return nil
            }
            let alreadyDone = message.mediaURL != nil
                && (message.mediaStatus == MediaStatus.done.rawValue || message.mediaStatus == MediaStatus.read.rawValue)
            if alreadyDone && !includeCompleted {
                return nil
            }
            return AttachmentOwner(
                transcriptID: nil,
                messageID: message.messageID,
                conversationID: message.conversationID,
                category: message.category,
                content: message.content,
                mediaName: message.name,
                mediaURL: message.mediaURL,
                mediaMimeType: message.mediaMimeType,
                mediaKey: message.mediaKey,
                mediaDigest: message.mediaDigest,
                mediaStatus: message.mediaStatus,
            )
        }
    }
    
    private func persistCompletedDownload(
        owner: AttachmentOwner,
        fileName: String,
        destinationURL: URL,
        response: AttachmentResponse,
    ) async throws -> Bool {
        if let transcriptID = owner.transcriptID {
            let result = try await userStore.transcriptMessages.updateDownloadedChild(
                transcriptID: transcriptID,
                messageID: owner.messageID,
                mediaURL: fileName,
                mediaStatus: MediaStatus.done.rawValue,
                mediaCategories: MessageCategory.allMediaCategoryRawValues,
            )
            guard result.updated else {
                try? FileManager.default.removeItem(at: destinationURL)
                return false
            }
            await eventBus.emit(
                .transcriptMediaStatusUpdated(
                    transcriptID: transcriptID,
                    messageID: owner.messageID,
                    mediaStatus: .done,
                    mediaURL: fileName,
                ),
            )
            if result.transcriptCompleted,
               let parent = try await userStore.messages.fetch(id: transcriptID)
            {
                await eventBus.emit(
                    .messageMediaStatusUpdated(
                        messageID: transcriptID,
                        conversationID: parent.conversationID,
                        mediaStatus: .done,
                        mediaURL: nil,
                    ),
                )
            }
        } else {
            let isShareable: Bool?
            if let content = owner.content, let existingExtra = AttachmentExtra.decode(from: content) {
                isShareable = existingExtra.isShareable
            } else {
                isShareable = true
            }
            let updatedExtra = AttachmentExtra(
                attachmentID: response.attachmentID,
                createdAt: response.createdAt,
                isShareable: isShareable,
            ).encodedJSONString()
            let updated = try await userStore.messages.updateMediaMessage(
                id: owner.messageID,
                mediaURL: fileName,
                mediaStatus: MediaStatus.done.rawValue,
                content: updatedExtra,
            )
            guard updated else {
                try? FileManager.default.removeItem(at: destinationURL)
                if owner.category.hasSuffix("_VIDEO"),
                   let thumbURL = storageLocation.videoThumbnailURL(videoFilename: fileName)
                {
                    try? FileManager.default.removeItem(at: thumbURL)
                }
                return false
            }
            if let conversationID = owner.conversationID {
                await eventBus.emit(
                    .messageMediaStatusUpdated(
                        messageID: owner.messageID,
                        conversationID: conversationID,
                        mediaStatus: .done,
                        mediaURL: fileName,
                    ),
                )
            }
        }
        return true
    }
    
    private func markDownloadStatus(
        owner: AttachmentOwner,
        status: MediaStatus,
    ) async {
        guard lease.isActive else {
            return
        }
        do {
            if let transcriptID = owner.transcriptID {
                let updated = try await userStore.transcriptMessages.updateMediaStatusIfEligible(
                    transcriptID: transcriptID,
                    messageID: owner.messageID,
                    mediaStatus: status.rawValue,
                )
                if updated {
                    await eventBus.emit(
                        .transcriptMediaStatusUpdated(
                            transcriptID: transcriptID,
                            messageID: owner.messageID,
                            mediaStatus: status,
                            mediaURL: nil,
                        ),
                    )
                }
            } else {
                let updated = try await userStore.messages.updateMediaStatusIfEligible(
                    id: owner.messageID,
                    mediaStatus: status.rawValue,
                )
                if updated, let conversationID = owner.conversationID {
                    await eventBus.emit(
                        .messageMediaStatusUpdated(
                            messageID: owner.messageID,
                            conversationID: conversationID,
                            mediaStatus: status,
                            mediaURL: owner.mediaURL,
                        ),
                    )
                }
            }
        } catch {
            if !MessagingEngineError.isLifecycleInterruption(error) {
                logger.warning(
                    category: "AttachmentTransferPipeline",
                    message: "Failed updating download status",
                    metadata: [
                        "messageID": owner.messageID,
                        "status": status.rawValue,
                        "error": "\(error)",
                    ],
                )
            }
        }
    }
    
    private func resolvedDownloadURL(
        for owner: AttachmentOwner,
        filename: String,
    ) -> URL? {
        if let transcriptID = owner.transcriptID {
            return storageLocation.transcriptFileURL(transcriptID: transcriptID, filename: filename)
        }
        let directory = AttachmentStorageDirectory(messageCategory: owner.category) ?? .files
        return storageLocation.fileURL(for: directory, filename: filename)
    }
    
    private static func resolvedDownloadFilename(for owner: AttachmentOwner) -> String {
        let originalExtension: String?
        if let mediaName = owner.mediaName,
           let dotIndex = mediaName.lastIndex(of: ".")
        {
            let suffix = String(mediaName[mediaName.index(after: dotIndex)...]).lowercased()
            originalExtension = AttachmentStorageLocation.isSafePathComponent(suffix) ? suffix : nil
        } else {
            originalExtension = nil
        }
        let mimeExtension = AttachmentStorageLocation.pathExtension(forMIMEType: owner.mediaMimeType)
        let extensionName: String?
        if owner.category.hasSuffix("_VIDEO") {
            extensionName = "mp4"
        } else if owner.category.hasSuffix("_IMAGE") {
            extensionName = mimeExtension ?? originalExtension ?? "jpg"
        } else if owner.category.hasSuffix("_AUDIO") {
            extensionName = "ogg"
        } else {
            extensionName = originalExtension ?? mimeExtension
        }
        if let extensionName, !extensionName.isEmpty {
            return "\(owner.messageID).\(extensionName)"
        }
        return owner.messageID
    }
    
    static func isConnectionFailure(_ error: any Error) -> Bool {
        let code: Int
        switch error {
        case HTTPClient.HTTPClientError.requestDispatchDelayed:
            return true
        case let HTTPClient.HTTPClientError.transportFailed(value, _):
            code = value
        case let AttachmentTransferError.transportFailed(value, _):
            code = value
        default:
            return false
        }
        return [
            NSURLErrorNotConnectedToInternet,
            NSURLErrorTimedOut,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorCannotFindHost,
            NSURLErrorCannotConnectToHost,
            NSURLErrorDNSLookupFailed,
            NSURLErrorDataNotAllowed,
        ].contains(code)
    }
    
    private static func parseISO8601Date(_ string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }
    
    private func signalUploadWake() {
        if let continuation = uploadWakeContinuation {
            uploadWakeContinuation = nil
            continuation.resume()
        } else {
            hasPendingUploadWake = true
        }
    }
    
    private func waitForUploadWake() async {
        guard isRunning && !Task.isCancelled else {
            return
        }
        if hasPendingUploadWake {
            hasPendingUploadWake = false
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if !isRunning || Task.isCancelled || hasPendingUploadWake {
                    hasPendingUploadWake = false
                    continuation.resume()
                    return
                }
                uploadWakeContinuation = continuation
            }
        } onCancel: {
            Task {
                await self.signalUploadWake()
            }
        }
    }
    
    private func waitForUploadWakeOrTimeout(_ delay: Duration) async {
        let sleeper = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
                await self?.signalUploadWake()
            } catch {
                return
            }
        }
        await waitForUploadWake()
        sleeper.cancel()
    }
    
    private func signalRecoveryWake() {
        if let continuation = recoveryWakeContinuation {
            recoveryWakeContinuation = nil
            continuation.resume()
        } else {
            hasPendingRecoveryWake = true
        }
    }
    
    private func waitForRecoveryWake() async {
        guard isRunning && !Task.isCancelled else {
            return
        }
        if hasPendingRecoveryWake {
            hasPendingRecoveryWake = false
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if !isRunning || Task.isCancelled || hasPendingRecoveryWake {
                    hasPendingRecoveryWake = false
                    continuation.resume()
                    return
                }
                recoveryWakeContinuation = continuation
            }
        } onCancel: {
            Task {
                await self.signalRecoveryWake()
            }
        }
    }
    
    private func waitForRecoveryWakeOrTimeout(_ delay: Duration) async {
        let sleeper = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
                await self?.signalRecoveryWake()
            } catch {
                return
            }
        }
        await waitForRecoveryWake()
        sleeper.cancel()
    }
    
}
