import Foundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

actor SendPipeline {
    
    private struct ResolvedJobTarget: Sendable {
        let messageID: String?
        let conversationID: String?
        let recipientID: String?
        let sessionID: String?
        let storedParams: BlazeMessageParam?
        let resendMessageID: String?
    }
    
    private enum RetryTarget: Hashable {
        case conversation(String)
        case resendJob(String)
    }
    
    private static let rpcTimeout: Duration = .seconds(10)
    private static let baseRetryDelay: Duration = .milliseconds(500)
    private static let maxRetryDelay: Duration = .seconds(15)
    private static let maxChecksumRetryCount = 3
    private let account: MessagingAccountContext
    private let jobScheduler: JobScheduler
    private let attachmentPipeline: AttachmentTransferPipeline?
    private let expiredMessageScheduler: ExpiredMessageScheduler?
    private let lease: ExclusiveLease
    private let userStore: UserStore
    private let userDefaults: AccountUserDefaults
    private let webSocketClient: WebSocketClient
    private let conversationSynchronizer: ConversationSynchronizer
    private let plainEncoder: PlainOutgoingEncoder
    private let signalEncoder: SignalOutgoingEncoder
    private let categoryRegistry: OutgoingCategoryRegistry
    private let eventBus: MessagingEventBus
    private let logger: MixinLogger
    private let reporter: MixinErrorReporter
    
    private var retries: [RetryTarget: (after: ContinuousClock.Instant, delay: Duration)] = [:]
    private var directDrains: [UUID: Task<MessagingEngine.DrainOutcome, any Error>] = [:]
    private var isProcessingJob = false
    private var isRunning = false
    private var drainTask: Task<Void, Never>?
    private var wakeContinuation: CheckedContinuation<Void, Never>?
    private var hasPendingWake = false
    
    init(
        account: MessagingAccountContext,
        sessionPrivateKey: Ed25519PrivateKey,
        lease: ExclusiveLease,
        userStore: UserStore,
        userDefaults: AccountUserDefaults,
        signalEngine: SignalProtocolEngine,
        webSocketClient: WebSocketClient,
        conversationSynchronizer: ConversationSynchronizer,
        signalCoordinator: SignalSessionCoordinator,
        jobScheduler: JobScheduler,
        attachmentPipeline: AttachmentTransferPipeline?,
        expiredMessageScheduler: ExpiredMessageScheduler?,
        eventBus: MessagingEventBus,
        logger: MixinLogger,
        reporter: MixinErrorReporter,
    ) {
        self.jobScheduler = jobScheduler
        self.attachmentPipeline = attachmentPipeline
        self.expiredMessageScheduler = expiredMessageScheduler
        self.account = account
        self.lease = lease
        self.userStore = userStore
        self.userDefaults = userDefaults
        self.webSocketClient = webSocketClient
        self.conversationSynchronizer = conversationSynchronizer
        let plainEncoder = PlainOutgoingEncoder()
        let signalEncoder = SignalOutgoingEncoder(
            signalEngine: signalEngine,
            signalCoordinator: signalCoordinator,
        )
        let encryptedEncoder = EncryptedOutgoingEncoder(
            account: account,
            sessionPrivateKey: sessionPrivateKey,
            userStore: userStore,
            conversationSynchronizer: conversationSynchronizer,
            logger: logger,
        )
        self.plainEncoder = plainEncoder
        self.signalEncoder = signalEncoder
        self.categoryRegistry = OutgoingCategoryRegistry(
            encoders: [
                plainEncoder,
                signalEncoder,
                encryptedEncoder,
            ],
        )
        self.eventBus = eventBus
        self.logger = logger
        self.reporter = reporter
    }
    
    deinit {
        drainTask?.cancel()
        wakeContinuation?.resume()
    }
    
    func startContinuousDrain() {
        guard !isRunning else {
            return
        }
        isRunning = true
        drainTask = Task { [weak self] in
            await self?.runLoop()
        }
    }
    
    func stop() async {
        isRunning = false
        let task = drainTask
        drainTask = nil
        task?.cancel()
        let direct = Array(directDrains.values)
        for drain in direct {
            drain.cancel()
        }
        signalWake()
        await task?.value
        for drain in direct {
            _ = await drain.result
        }
        retries.removeAll()
    }
    
    func wake() {
        signalWake()
    }
    
    /// Failures from before the connection was restored must not delay the jobs any longer.
    func resumeAfterReconnection() {
        retries.removeAll()
        signalWake()
    }
    
    func hasPendingOutgoingJobs() async throws(MessagingEngineError) -> Bool {
        do {
            return try await nextOutgoingJob(excludingConversations: [], excludingJobIDs: []) != nil
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func hasActiveOrPendingOutgoingWork() async throws(MessagingEngineError) -> Bool {
        if isProcessingJob {
            return true
        }
        return try await hasPendingOutgoingJobs()
    }
    
    func enqueueOutgoing(
        _ request: OutgoingMessageRequest,
    ) async throws(MessagingEngineError) -> Message {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard !request.conversationID.isEmpty else {
            throw .invalidConversation(request.conversationID)
        }
        guard !request.messageID.isEmpty else {
            throw .invalidMessage("Message ID must not be empty")
        }
        
        let requestedQuoteID = request.quoteMessageID.flatMap { $0.isEmpty ? nil : $0 }
        do {
            let existingConversation = try await userStore.conversations.fetch(id: request.conversationID)
            if existingConversation?.status == ConversationStatus.quit.rawValue {
                throw MessagingEngineError.invalidConversation(request.conversationID)
            }
            
            let resolvedCategory: MessageCategory
            let content: String?
            let outgoingData: String?
            let requiresUpload: Bool
            let transcriptMessages: [TranscriptMessage]
            let mediaURL: String?
            let mediaMimeType: String?
            let mediaSize: Int64?
            let mediaDuration: Int64?
            let mediaWidth: Int?
            let mediaHeight: Int?
            let mediaKey: Data?
            let mediaDigest: Data?
            let mediaStatus: String?
            let mediaWaveform: Data?
            let thumbImage: String?
            let thumbURL: String?
            let name: String?
            let stickerID: String?
            let sharedUserID: String?
            let quoteMessageID: String?
            let caption: String?
            let botRecipientID: String?
            let mentionsJSON: Data?
            
            switch request.payload {
            case let .text(rawText, security):
                let truncated = MessagingTextSupport.truncateUTF8(
                    rawText,
                    maxBytes: MessagingTextSupport.maxTextByteCount,
                )
                let bot: (userID: String, category: MessageCategory?)? = if existingConversation?.category == ConversationCategory.group.rawValue {
                    try await MessageMentionSupport.groupBotRecipient(
                        content: truncated,
                        conversationID: request.conversationID,
                        userStore: userStore,
                    )
                } else {
                    nil
                }
                if let bot {
                    botRecipientID = bot.userID
                    if security == .encrypted {
                        resolvedCategory = .encryptedText
                    } else {
                        resolvedCategory = bot.category ?? .signalText
                    }
                } else {
                    botRecipientID = nil
                    resolvedCategory = request.payload.initialCategory
                }
                let mentionNumbers = MessageMentionDetector.identityNumbers(from: truncated)
                let mentionsMap = try await userStore.users.fetchMentionsMap(identityNumbers: mentionNumbers)
                mentionsJSON = mentionsMap.isEmpty ? nil : try? JSONEncoder.default.encode(mentionsMap)
                content = truncated
                outgoingData = nil
                requiresUpload = false
                transcriptMessages = []
                mediaURL = nil
                mediaMimeType = nil
                mediaSize = nil
                mediaDuration = nil
                mediaWidth = nil
                mediaHeight = nil
                mediaKey = nil
                mediaDigest = nil
                mediaStatus = nil
                mediaWaveform = nil
                thumbImage = nil
                thumbURL = nil
                name = nil
                stickerID = nil
                sharedUserID = nil
                quoteMessageID = requestedQuoteID
                caption = nil
                
            case let .post(rawPost, _):
                resolvedCategory = request.payload.initialCategory
                content = MessagingTextSupport.truncateUTF8(
                    rawPost,
                    maxBytes: MessagingTextSupport.maxTextByteCount,
                )
                outgoingData = nil
                requiresUpload = false
                transcriptMessages = []
                mediaURL = nil
                mediaMimeType = nil
                mediaSize = nil
                mediaDuration = nil
                mediaWidth = nil
                mediaHeight = nil
                mediaKey = nil
                mediaDigest = nil
                mediaStatus = nil
                mediaWaveform = nil
                thumbImage = nil
                thumbURL = nil
                name = nil
                stickerID = nil
                sharedUserID = nil
                quoteMessageID = requestedQuoteID
                caption = nil
                botRecipientID = nil
                mentionsJSON = nil
                
            case let .sticker(rawStickerID, assetURL, _):
                guard !rawStickerID.isEmpty, UUID(uuidString: rawStickerID) != nil else {
                    throw MessagingEngineError.invalidMessage("Sticker ID must be a valid UUID")
                }
                resolvedCategory = request.payload.initialCategory
                let encoded = try JSONEncoder.default.encode(TransferStickerData(stickerID: rawStickerID))
                content = encoded.base64EncodedString()
                outgoingData = nil
                requiresUpload = false
                transcriptMessages = []
                mediaURL = assetURL
                mediaMimeType = nil
                mediaSize = nil
                mediaDuration = nil
                mediaWidth = nil
                mediaHeight = nil
                mediaKey = nil
                mediaDigest = nil
                mediaStatus = assetURL != nil ? MediaStatus.pending.rawValue : nil
                mediaWaveform = nil
                thumbImage = nil
                thumbURL = nil
                name = nil
                stickerID = rawStickerID
                sharedUserID = nil
                quoteMessageID = nil
                caption = nil
                botRecipientID = nil
                mentionsJSON = nil
                
            case let .contact(rawUserID, _):
                guard !rawUserID.isEmpty, UUID(uuidString: rawUserID) != nil else {
                    throw MessagingEngineError.invalidMessage("Contact user ID must be a valid UUID")
                }
                resolvedCategory = request.payload.initialCategory
                let encoded = try JSONEncoder.default.encode(TransferContactData(userID: rawUserID))
                content = encoded.base64EncodedString()
                outgoingData = nil
                requiresUpload = false
                transcriptMessages = []
                mediaURL = nil
                mediaMimeType = nil
                mediaSize = nil
                mediaDuration = nil
                mediaWidth = nil
                mediaHeight = nil
                mediaKey = nil
                mediaDigest = nil
                mediaStatus = nil
                mediaWaveform = nil
                thumbImage = nil
                thumbURL = nil
                name = nil
                stickerID = nil
                sharedUserID = rawUserID
                quoteMessageID = requestedQuoteID
                caption = nil
                botRecipientID = nil
                mentionsJSON = nil
                
            case let .location(location, _):
                resolvedCategory = request.payload.initialCategory
                let encoded = try JSONEncoder.default.encode(location)
                content = String(decoding: encoded, as: UTF8.self)
                outgoingData = nil
                requiresUpload = false
                transcriptMessages = []
                mediaURL = nil
                mediaMimeType = nil
                mediaSize = nil
                mediaDuration = nil
                mediaWidth = nil
                mediaHeight = nil
                mediaKey = nil
                mediaDigest = nil
                mediaStatus = nil
                mediaWaveform = nil
                thumbImage = nil
                thumbURL = nil
                name = nil
                stickerID = nil
                sharedUserID = nil
                quoteMessageID = requestedQuoteID
                caption = nil
                botRecipientID = nil
                mentionsJSON = nil
                
            case let .appCard(appCard):
                if let appID = appCard.appID {
                    guard !appID.isEmpty, UUID(uuidString: appID) != nil else {
                        throw MessagingEngineError.invalidMessage("App card app_id must be a valid UUID")
                    }
                }
                resolvedCategory = .appCard
                let encoded = try JSONEncoder.default.encode(appCard)
                content = encoded.base64EncodedString()
                outgoingData = nil
                requiresUpload = false
                transcriptMessages = []
                mediaURL = nil
                mediaMimeType = nil
                mediaSize = nil
                mediaDuration = nil
                mediaWidth = nil
                mediaHeight = nil
                mediaKey = nil
                mediaDigest = nil
                mediaStatus = nil
                mediaWaveform = nil
                thumbImage = nil
                thumbURL = nil
                name = nil
                stickerID = nil
                sharedUserID = nil
                quoteMessageID = nil
                caption = nil
                botRecipientID = nil
                mentionsJSON = nil
                
            case let .image(draft, _), let .video(draft, _):
                guard !draft.mediaURL.isEmpty else {
                    throw MessagingEngineError.invalidMessage("Attachment media URL must not be empty")
                }
                guard let width = draft.width, let height = draft.height, width > 0, height > 0 else {
                    throw MessagingEngineError.invalidMessage("Image and video dimensions must be positive")
                }
                resolvedCategory = request.payload.initialCategory
                content = draft.existingAttachment?.encodedJSONString()
                outgoingData = nil
                requiresUpload = true
                transcriptMessages = []
                mediaURL = draft.mediaURL
                mediaMimeType = draft.mimeType
                mediaSize = draft.size
                mediaDuration = draft.duration
                mediaWidth = width
                mediaHeight = height
                mediaKey = draft.existingMediaKey
                mediaDigest = draft.existingMediaDigest
                mediaStatus = MediaStatus.pending.rawValue
                mediaWaveform = nil
                thumbImage = draft.thumbnail
                thumbURL = nil
                name = draft.name
                stickerID = nil
                sharedUserID = nil
                quoteMessageID = requestedQuoteID
                caption = draft.caption
                botRecipientID = nil
                mentionsJSON = nil
                
            case let .audio(draft, _):
                guard !draft.mediaURL.isEmpty else {
                    throw MessagingEngineError.invalidMessage("Audio media URL must not be empty")
                }
                resolvedCategory = request.payload.initialCategory
                content = draft.existingAttachment?.encodedJSONString()
                outgoingData = nil
                requiresUpload = true
                transcriptMessages = []
                mediaURL = draft.mediaURL
                mediaMimeType = draft.mimeType
                mediaSize = draft.size
                mediaDuration = draft.duration
                mediaWidth = nil
                mediaHeight = nil
                mediaKey = draft.existingMediaKey
                mediaDigest = draft.existingMediaDigest
                mediaStatus = MediaStatus.pending.rawValue
                mediaWaveform = draft.waveform
                thumbImage = nil
                thumbURL = nil
                name = draft.name
                stickerID = nil
                sharedUserID = nil
                quoteMessageID = requestedQuoteID
                caption = nil
                botRecipientID = nil
                mentionsJSON = nil
                
            case let .data(draft, _):
                guard !draft.mediaURL.isEmpty else {
                    throw MessagingEngineError.invalidMessage("File media URL must not be empty")
                }
                guard draft.size > 0 else {
                    throw MessagingEngineError.invalidMessage("File size must be positive")
                }
                resolvedCategory = request.payload.initialCategory
                content = draft.existingAttachment?.encodedJSONString()
                outgoingData = nil
                requiresUpload = true
                transcriptMessages = []
                mediaURL = draft.mediaURL
                mediaMimeType = draft.mimeType
                mediaSize = draft.size
                mediaDuration = nil
                mediaWidth = nil
                mediaHeight = nil
                mediaKey = draft.existingMediaKey
                mediaDigest = draft.existingMediaDigest
                mediaStatus = MediaStatus.pending.rawValue
                mediaWaveform = nil
                thumbImage = nil
                thumbURL = nil
                name = draft.name
                stickerID = nil
                sharedUserID = nil
                quoteMessageID = requestedQuoteID
                caption = nil
                botRecipientID = nil
                mentionsJSON = nil
                
            case let .live(live, _):
                resolvedCategory = request.payload.initialCategory
                let encoded = try JSONEncoder.default.encode(live)
                content = String(decoding: encoded, as: UTF8.self)
                outgoingData = encoded.base64EncodedString()
                requiresUpload = false
                transcriptMessages = []
                mediaURL = live.url
                mediaMimeType = nil
                mediaSize = nil
                mediaDuration = nil
                mediaWidth = live.width
                mediaHeight = live.height
                mediaKey = nil
                mediaDigest = nil
                mediaStatus = nil
                mediaWaveform = nil
                thumbImage = nil
                thumbURL = live.thumbURL
                name = nil
                stickerID = nil
                sharedUserID = nil
                quoteMessageID = requestedQuoteID
                caption = nil
                botRecipientID = nil
                mentionsJSON = nil
                
            case let .transcript(rawChildren, security):
                guard !rawChildren.isEmpty else {
                    throw MessagingEngineError.invalidMessage("Transcript must contain at least one child message")
                }
                resolvedCategory = request.payload.initialCategory
                let normalizedChildren = Self.normalizeOutgoingTranscriptChildren(
                    rawChildren,
                    transcriptID: request.messageID,
                    security: security,
                )
                let localContents = normalizedChildren
                    .sorted { $0.createdAt < $1.createdAt }
                    .map(TranscriptLocalContent.init(transcriptMessage:))
                let encodedLocal = try JSONEncoder.default.encode(localContents)
                content = String(decoding: encodedLocal, as: UTF8.self)
                outgoingData = nil
                requiresUpload = true
                transcriptMessages = normalizedChildren
                mediaURL = nil
                mediaMimeType = nil
                mediaSize = nil
                mediaDuration = nil
                mediaWidth = nil
                mediaHeight = nil
                mediaKey = nil
                mediaDigest = nil
                mediaStatus = MediaStatus.pending.rawValue
                mediaWaveform = nil
                thumbImage = nil
                thumbURL = nil
                name = nil
                stickerID = nil
                sharedUserID = nil
                quoteMessageID = requestedQuoteID
                caption = nil
                botRecipientID = nil
                mentionsJSON = nil
            }
            
            let message = Message(
                messageID: request.messageID,
                conversationID: request.conversationID,
                userID: account.userID,
                category: resolvedCategory.rawValue,
                content: content,
                mediaURL: mediaURL,
                mediaMimeType: mediaMimeType,
                mediaSize: mediaSize,
                mediaDuration: mediaDuration,
                mediaWidth: mediaWidth,
                mediaHeight: mediaHeight,
                mediaHash: nil,
                mediaKey: mediaKey,
                mediaDigest: mediaDigest,
                mediaStatus: mediaStatus,
                mediaWaveform: mediaWaveform,
                thumbImage: thumbImage,
                thumbURL: thumbURL,
                status: MessageStatus.sending.rawValue,
                action: nil,
                participantID: nil,
                snapshotID: nil,
                name: name,
                stickerID: stickerID,
                sharedUserID: sharedUserID,
                quoteMessageID: quoteMessageID,
                quoteContent: nil,
                createdAt: request.createdAt ?? Date().rfc3339String(),
                albumID: nil,
                caption: caption,
            )
            let result = try await jobScheduler.submitOutgoing(
                message: message,
                transcriptMessages: transcriptMessages,
                recipientID: request.recipientID,
                botRecipientID: botRecipientID,
                outgoingData: outgoingData,
                requiresUpload: requiresUpload,
                mentionsJSON: mentionsJSON,
                expireIn: request.expireIn,
                silentNotification: request.silentNotification,
            )
            if !result.inserted {
                guard result.message.userID == account.userID,
                      result.message.conversationID == request.conversationID
                else {
                    throw MessagingEngineError.invalidMessage("Message ID is already in use")
                }
            }
            return result.message
        } catch {
            if case StorageError.queryFailed = error {
                reporter.report(error: error)
            }
            throw MessagingEngineError.map(error)
        }
    }
    
    func recallMessage(
        messageID: String,
        conversationID: String,
    ) async throws(MessagingEngineError) {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard !conversationID.isEmpty else {
            throw .invalidConversation(conversationID)
        }
        guard !messageID.isEmpty else {
            throw .invalidMessage("Message ID must not be empty")
        }
        do {
            let recallJob = try Job.makeRecallMessageJob(
                messageID: messageID,
                conversationID: conversationID,
            )
            guard let target = try await jobScheduler.submitRecall(
                messageID: messageID,
                conversationID: conversationID,
                actorUserID: account.userID,
                recallJob: recallJob,
            ) else {
                throw MessagingEngineError.invalidMessage("Message is no longer eligible for recall")
            }
            if let attachmentPipeline {
                await attachmentPipeline.cancelTransfersAndRemoveFiles(
                    for: target.message,
                    transcriptChildIDs: target.transcriptChildIDs,
                )
            } else if lease.isActive {
                RecalledAttachment.remove(for: target.message, userStore: userStore, logger: logger)
            }
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func pinMessages(
        messageIDs: [String],
        conversationID: String,
    ) async throws(MessagingEngineError) {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard !conversationID.isEmpty else {
            throw .invalidConversation(conversationID)
        }
        guard messageIDs.contains(where: { !$0.isEmpty }) else {
            throw .invalidMessage("Pin message IDs must not be empty")
        }
        do {
            guard let conversation = try await userStore.conversations.fetch(id: conversationID),
                  conversation.status != ConversationStatus.quit.rawValue
            else {
                throw MessagingEngineError.invalidConversation(conversationID)
            }
            let noticeMessageID = UUID().uuidString.lowercased()
            let createdAt = Date().rfc3339String()
            let notices = try await PinMessageNotices(
                messageIDs: messageIDs,
                firstNoticeID: noticeMessageID,
                conversationID: conversationID,
                userID: account.userID,
                createdAt: createdAt,
                includeMissing: false,
                userStore: userStore,
            )
            guard let bannerID = notices.bannerMessageID else {
                throw MessagingEngineError.invalidMessage("No matching messages to pin")
            }
            let pinJob = try Job.makePinMessageJob(
                messageID: noticeMessageID,
                pinMessageIDs: notices.pinnedIDs,
                conversationID: conversationID,
                action: .pin,
            )
            try await jobScheduler.submitPinUpdate(
                pinMutation: .pin(
                    conversationID: conversationID,
                    messageIDs: notices.pinnedIDs,
                    createdAt: createdAt,
                ),
                noticeMessages: notices.messages,
                noticeMentions: notices.mentions,
                pinJob: pinJob,
            )
            PinBannerSupport.setBanner(
                noticeMessageID: bannerID,
                conversationID: conversationID,
                userDefaults: userDefaults,
            )
            for notice in notices.messages {
                await eventBus.emit(.messageInserted(
                    messageID: notice.messageID,
                    conversationID: conversationID,
                    origin: .local,
                ))
            }
            await eventBus.emit(
                .messagesPinned(
                    conversationID: conversationID,
                    messageIDs: notices.pinnedIDs,
                    noticeMessageID: bannerID,
                ),
            )
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    func unpinMessages(
        messageIDs: [String],
        conversationID: String,
    ) async throws(MessagingEngineError) {
        guard lease.isActive else {
            throw .lifecycleInterrupted
        }
        guard !conversationID.isEmpty else {
            throw .invalidConversation(conversationID)
        }
        var seen: Set<String> = []
        let targetIDs = messageIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !targetIDs.isEmpty else {
            throw .invalidMessage("Unpin message IDs must not be empty")
        }
        do {
            guard let conversation = try await userStore.conversations.fetch(id: conversationID),
                  conversation.status != ConversationStatus.quit.rawValue
            else {
                throw MessagingEngineError.invalidConversation(conversationID)
            }
            let pinJob = try Job.makePinMessageJob(
                messageID: UUID().uuidString.lowercased(),
                pinMessageIDs: targetIDs,
                conversationID: conversationID,
                action: .unpin,
            )
            try await jobScheduler.submitPinUpdate(
                pinMutation: .unpin(
                    conversationID: conversationID,
                    messageIDs: targetIDs,
                ),
                noticeMessages: [],
                noticeMentions: [],
                pinJob: pinJob,
            )
            try await PinBannerSupport.clearBannerIfMatching(
                referencedMessageIDs: targetIDs,
                conversationID: conversationID,
                userStore: userStore,
                userDefaults: userDefaults,
            )
            await eventBus.emit(
                .messagesUnpinned(
                    conversationID: conversationID,
                    messageIDs: targetIDs,
                ),
            )
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    /// Share Extension bounded direct-send mode: drains pending outgoing jobs until empty or `deadline`.
    /// Unfinished jobs remain in `UserStore.jobs` for Main App pickup.
    func drainOutgoing(
        deadline: ContinuousClock.Instant,
    ) async throws(MessagingEngineError) -> MessagingEngine.DrainOutcome {
        let id = UUID()
        let task = Task<MessagingEngine.DrainOutcome, any Error> {
            let clock = ContinuousClock()
            while !Task.isCancelled && clock.now < deadline {
                guard lease.isActive else {
                    throw MessagingEngineError.lifecycleInterrupted
                }
                let step = await processNextJob(deadline: deadline)
                switch step {
                case .processed:
                    continue
                case .empty:
                    return .drained
                case .waitReconnect, .retryLater:
                    let remaining = clock.now.duration(to: deadline)
                    guard remaining > .zero else {
                        return .deadlineReached
                    }
                    let sleepDuration = remaining < Self.baseRetryDelay ? remaining : Self.baseRetryDelay
                    try? await Task.sleep(for: sleepDuration)
                case .stopLoop:
                    if !Task.isCancelled, lease.isActive, clock.now >= deadline {
                        return .deadlineReached
                    }
                    throw MessagingEngineError.lifecycleInterrupted
                }
            }
            try Task.checkCancellation()
            return .deadlineReached
        }
        directDrains[id] = task
        defer { directDrains.removeValue(forKey: id) }
        do {
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch {
            throw MessagingEngineError.map(error)
        }
    }
    
    private enum DrainStep {
        case empty
        case processed
        case retryLater
        case waitReconnect
        case stopLoop
    }
    
    private func runLoop() async {
        var failureCount = 0
        while isRunning && !Task.isCancelled {
            guard lease.isActive else {
                return
            }
            let step = await processNextJob(deadline: nil)
            switch step {
            case .processed:
                failureCount = 0
            case .empty:
                failureCount = 0
                await waitForWake()
            case .waitReconnect:
                failureCount = 0
                await waitForWake()
            case .retryLater:
                failureCount += 1
                let multiplier = 1 << min(failureCount - 1, 5)
                let rawDelay = Self.baseRetryDelay * multiplier
                let delay = rawDelay < Self.maxRetryDelay ? rawDelay : Self.maxRetryDelay
                await waitForWakeOrTimeout(delay)
            case .stopLoop:
                return
            }
        }
    }
    
    private func processNextJob(deadline: ContinuousClock.Instant?) async -> DrainStep {
        guard !isProcessingJob else {
            return .retryLater
        }
        isProcessingJob = true
        defer { isProcessingJob = false }
        let selected: (job: Job, target: ResolvedJobTarget)?
        var deferredConversations: Set<String> = []
        var deferredJobs: Set<String> = []
        let now = ContinuousClock.now
        for (target, retry) in retries where retry.after > now {
            switch target {
            case let .conversation(id):
                deferredConversations.insert(id)
            case let .resendJob(id):
                deferredJobs.insert(id)
            }
        }
        do {
            selected = try await nextOutgoingJob(
                excludingConversations: deferredConversations,
                excludingJobIDs: deferredJobs,
            )
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                return .stopLoop
            }
            logger.error(
                category: "SendPipeline",
                message: "Failed to fetch outgoing job",
                metadata: ["error": "\(error)"],
            )
            return .retryLater
        }
        guard let (job, target) = selected else {
            if deferredConversations.isEmpty && deferredJobs.isEmpty {
                retries.removeAll()
                return .empty
            }
            return .retryLater
        }
        let retryTarget: RetryTarget? = job.action == Job.Action.resendMessage.rawValue
            ? .resendJob(job.jobID)
            : target.conversationID.map(RetryTarget.conversation)
        
        do {
            switch job.action {
            case Job.Action.sendMessage.rawValue:
                try await executeSendMessageJob(job, target: target, deadline: deadline)
            case Job.Action.resendMessage.rawValue:
                try await executeResendMessageJob(job, target: target, deadline: deadline)
            default:
                try await userStore.jobs.delete(id: job.jobID)
            }
            if let retryTarget {
                retries.removeValue(forKey: retryTarget)
            }
            return .processed
        } catch let requestError as WebSocketClient.RequestError {
            let step = await handleWebSocketFailure(requestError, for: job, target: target)
            if case .retryLater = step {
                return deferRetry(retryTarget)
            }
            return step
        } catch where MessagingEngineError.isPermanentHTTPRejection(error) {
            logger.warning(
                category: "SendPipeline",
                message: "Dropping outgoing job after HTTP rejection",
                metadata: [
                    "jobID": job.jobID,
                    "error": "\(error)",
                ],
            )
            await deletePermanentlyRejectedJob(job)
            return .processed
        } catch where MessagingEngineError.isPermanentSignalFailure(error) {
            logger.error(
                category: "SendPipeline",
                message: "Dropping outgoing job with unusable Signal identity or key",
                metadata: [
                    "jobID": job.jobID,
                    "action": job.action,
                    "error": "\(error)",
                ],
            )
            await deletePermanentlyRejectedJob(job)
            return .processed
        } catch let engineError as MessagingEngineError {
            if MessagingEngineError.isLifecycleInterruption(engineError) {
                return .stopLoop
            }
            switch engineError {
            case .invalidConversation, .invalidMessage, .encodingFailed:
                logger.warning(
                    category: "SendPipeline",
                    message: "Dropping permanently invalid outgoing job",
                    metadata: [
                        "jobID": job.jobID,
                        "error": "\(engineError)",
                    ],
                )
                await deletePermanentlyRejectedJob(job)
                return .processed
            default:
                return deferRetry(retryTarget)
            }
        } catch {
            if MessagingEngineError.isLifecycleInterruption(error) {
                return .stopLoop
            }
            logger.warning(
                category: "SendPipeline",
                message: "Outgoing job failed; will retry",
                metadata: [
                    "jobID": job.jobID,
                    "action": job.action,
                    "error": "\(error)",
                ],
            )
            return deferRetry(retryTarget)
        }
    }
    
    private func deferRetry(_ target: RetryTarget?) -> DrainStep {
        guard let target else {
            return .retryLater
        }
        let previous = retries[target]?.delay
        let delay = min(previous.map { $0 * 2 } ?? Self.baseRetryDelay, Self.maxRetryDelay)
        retries[target] = (.now.advanced(by: delay), delay)
        return .processed
    }
    
    private func executeSendMessageJob(
        _ job: Job,
        target: ResolvedJobTarget,
        deadline: ContinuousClock.Instant?,
    ) async throws {
        if target.storedParams?.category == MessageCategory.messageRecall.rawValue {
            try await executeControlOutgoingMessageJob(
                job,
                target: target,
                freshMessageID: true,
                deadline: deadline,
            )
            return
        }
        if target.storedParams?.category == MessageCategory.messagePin.rawValue {
            try await executeControlOutgoingMessageJob(
                job,
                target: target,
                freshMessageID: false,
                deadline: deadline,
            )
            return
        }
        guard let messageID = target.messageID, !messageID.isEmpty,
              let message = try await userStore.messages.fetch(id: messageID)
        else {
            try await userStore.jobs.delete(id: job.jobID)
            return
        }
        guard message.category != MessageCategory.messageRecall.rawValue,
              message.userID == account.userID,
              target.conversationID == nil || target.conversationID == message.conversationID
        else {
            try await userStore.jobs.delete(id: job.jobID)
            return
        }
        var queuedParams = target.storedParams
        var effectiveMessage = message
        for attempt in 0..<Self.maxChecksumRetryCount {
            try Task.checkCancellation()
            let conversation = try await conversationSynchronizer.ensureConversationReadyForSending(
                conversationID: message.conversationID,
                fallbackRecipientID: target.recipientID,
            )
            guard conversation.status == ConversationStatus.success.rawValue else {
                throw MessagingEngineError.invalidConversation(conversation.conversationID)
            }
            let expireIn = try await userStore.messages.resolveOutgoingExpireIn(
                messageID: messageID,
                queuedDuration: target.storedParams?.expireIn ?? 0,
                conversationDuration: conversation.expireIn ?? 0,
            )
            let rawContent = try await Self.resolveOutgoingPayloadContent(
                message: effectiveMessage,
                storedData: target.storedParams?.dataBase64,
                userStore: userStore,
            )
            var botRecipientID: String?
            var mentionUserIDs: [String]?
            if effectiveMessage.category.hasSuffix("_TEXT") {
                let isGroup = conversation.category == ConversationCategory.group.rawValue
                var bot: (userID: String, category: MessageCategory?)? = if isGroup {
                    try await MessageMentionSupport.groupBotRecipient(
                        content: rawContent,
                        conversationID: conversation.conversationID,
                        userStore: userStore,
                    )
                } else {
                    nil
                }
                if let incomplete = bot, incomplete.category == nil {
                    try await conversationSynchronizer.syncUsersIfNeeded(ids: [incomplete.userID])
                    bot = try await MessageMentionSupport.groupBotRecipient(
                        content: rawContent,
                        conversationID: conversation.conversationID,
                        userStore: userStore,
                    )
                    guard bot?.userID == incomplete.userID, bot?.category != nil else {
                        throw MessagingEngineError.transportUnavailable
                    }
                }
                if isGroup, let fixedID = queuedParams?.recipientID, !fixedID.isEmpty, bot?.userID != fixedID {
                    throw MessagingEngineError.invalidMessage("Group bot is no longer a participant")
                }
                if let bot, let botCategory = bot.category {
                    botRecipientID = bot.userID
                    let alreadyDowngradedToPlain = queuedParams?.recipientID == bot.userID
                        && queuedParams?.category == MessageCategory.plainText.rawValue
                        && effectiveMessage.category == MessageCategory.plainText.rawValue
                    let requiresEncryption = queuedParams?.category == MessageCategory.encryptedText.rawValue
                        || effectiveMessage.category == MessageCategory.encryptedText.rawValue
                    let category: String
                    if alreadyDowngradedToPlain {
                        category = MessageCategory.plainText.rawValue
                    } else if requiresEncryption {
                        category = MessageCategory.encryptedText.rawValue
                    } else {
                        category = botCategory.rawValue
                    }
                    if effectiveMessage.category != category || queuedParams?.category != category
                        || queuedParams?.recipientID != bot.userID
                    {
                        var params = queuedParams ?? BlazeMessageParam(
                            conversationID: message.conversationID,
                            category: effectiveMessage.category,
                            status: MessageStatus.sent.rawValue,
                            messageID: messageID,
                            quoteMessageID: effectiveMessage.quoteMessageID,
                            expireIn: expireIn,
                        )
                        params.recipientID = bot.userID
                        params.category = category
                        let envelope = BlazeMessage(id: job.jobID, action: .createMessage, params: params)
                        guard try await userStore.updateOutgoingRoute(
                            jobID: job.jobID,
                            messageID: messageID,
                            expectedCategories: [effectiveMessage.category],
                            category: category,
                            blazeMessage: try JSONEncoder.default.encode(envelope),
                        ) else {
                            return
                        }
                        queuedParams = params
                        effectiveMessage.category = category
                    }
                } else {
                    if isGroup, effectiveMessage.category == MessageCategory.encryptedText.rawValue
                        || (effectiveMessage.category == MessageCategory.plainText.rawValue
                            && MessageMentionDetector.groupBotIdentityNumber(from: rawContent) != nil)
                    {
                        throw MessagingEngineError.invalidMessage("Queued group bot is unavailable")
                    }
                    let numbers = MessageMentionDetector.identityNumbers(from: rawContent)
                        .filter { $0 != account.identityNumber }
                    if !numbers.isEmpty {
                        let userIDs = try await userStore.users.fetchUserIDs(identityNumbers: numbers)
                        if !userIDs.isEmpty {
                            mentionUserIDs = userIDs
                        }
                    }
                }
            }
            guard let encoder = categoryRegistry.encoder(for: effectiveMessage.category) else {
                return
            }
            let encodeContext = OutgoingEncodeContext(
                message: effectiveMessage,
                content: rawContent,
                recipientID: botRecipientID ?? queuedParams?.recipientID,
                expireIn: expireIn,
                deadline: deadline,
            )
            var param: BlazeMessageParam
            switch try await encoder.encode(context: encodeContext) {
            case let .encoded(encodedParam):
                param = encodedParam
            case let .fallbackToPlain(plainCategory, checksum):
                var params = queuedParams ?? BlazeMessageParam(
                    conversationID: message.conversationID,
                    recipientID: botRecipientID,
                    category: plainCategory.rawValue,
                    status: MessageStatus.sent.rawValue,
                    messageID: messageID,
                    quoteMessageID: effectiveMessage.quoteMessageID,
                    expireIn: expireIn,
                )
                params.category = plainCategory.rawValue
                if let botRecipientID {
                    params.recipientID = botRecipientID
                }
                let envelope = BlazeMessage(id: job.jobID, action: .createMessage, params: params)
                guard try await userStore.updateOutgoingRoute(
                    jobID: job.jobID,
                    messageID: messageID,
                    expectedCategories: [effectiveMessage.category],
                    category: plainCategory.rawValue,
                    blazeMessage: try JSONEncoder.default.encode(envelope),
                ) else {
                    return
                }
                queuedParams = params
                effectiveMessage.category = plainCategory.rawValue
                let fallbackContext = OutgoingEncodeContext(
                    message: effectiveMessage,
                    content: rawContent,
                    recipientID: botRecipientID ?? queuedParams?.recipientID,
                    expireIn: expireIn,
                    deadline: deadline,
                )
                switch try await plainEncoder.encode(context: fallbackContext) {
                case let .encoded(encodedParam):
                    param = encodedParam
                    param.conversationChecksum = checksum
                case .fallbackToPlain:
                    throw MessagingEngineError.encodingFailed
                }
            }
            if let stored = queuedParams {
                param.recipientID = stored.recipientID
                param.representativeID = stored.representativeID
                param.silentNotification = stored.silentNotification
                param.mentions = stored.mentions
            }
            if let botRecipientID {
                param.recipientID = botRecipientID
                param.mentions = nil
            } else if param.mentions == nil, let mentionUserIDs {
                param.mentions = mentionUserIDs
            }
            if param.conversationChecksum == nil {
                param.conversationChecksum = try await ConversationChecksumCalculator.checksum(
                    conversationID: message.conversationID,
                    in: userStore,
                )
            }
            
            let blazeMessage = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .createMessage,
                params: param,
            )
            let timeout = try MessagingDeadline.remainingTimeout(
                defaultTimeout: Self.rpcTimeout,
                deadline: deadline,
            )
            do {
                _ = try await webSocketClient.request(blazeMessage, timeout: timeout)
                let didUpdateStatus = try await userStore.completeOutgoingMessageJob(
                    jobID: job.jobID,
                    messageID: message.messageID,
                    status: MessageStatus.sent.rawValue,
                )
                if didUpdateStatus {
                    await eventBus.emit(
                        .messageStatusUpdated(
                            messageID: message.messageID,
                            status: .sent,
                        ),
                    )
                }
                await expiredMessageScheduler?.scheduleCheck()
                return
            } catch WebSocketClient.RequestError.response(let apiError)
                where apiError == .invalidConversationChecksum && attempt + 1 < Self.maxChecksumRetryCount
            {
                _ = try await conversationSynchronizer.syncConversation(
                    conversationID: message.conversationID,
                )
                continue
            }
        }
    }
    
    private func executeControlOutgoingMessageJob(
        _ job: Job,
        target: ResolvedJobTarget,
        freshMessageID: Bool,
        deadline: ContinuousClock.Instant?,
    ) async throws {
        guard var param = target.storedParams,
              let conversationID = target.conversationID,
              !conversationID.isEmpty
        else {
            try await userStore.jobs.delete(id: job.jobID)
            return
        }
        for attempt in 0..<Self.maxChecksumRetryCount {
            try Task.checkCancellation()
            let conversation = try await conversationSynchronizer.ensureConversationReadyForSending(
                conversationID: conversationID,
                fallbackRecipientID: target.recipientID,
            )
            guard conversation.status == ConversationStatus.success.rawValue else {
                throw MessagingEngineError.invalidConversation(conversationID)
            }
            if freshMessageID {
                param.messageID = UUID().uuidString.lowercased()
            }
            param.conversationChecksum = try await ConversationChecksumCalculator.checksum(
                conversationID: conversationID,
                in: userStore,
            )
            let blazeMessage = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .createMessage,
                params: param,
            )
            let timeout = try MessagingDeadline.remainingTimeout(
                defaultTimeout: Self.rpcTimeout,
                deadline: deadline,
            )
            do {
                _ = try await webSocketClient.request(blazeMessage, timeout: timeout)
                try await userStore.jobs.delete(id: job.jobID)
                return
            } catch WebSocketClient.RequestError.response(let apiError)
                where apiError == .invalidConversationChecksum && attempt + 1 < Self.maxChecksumRetryCount
            {
                _ = try await conversationSynchronizer.syncConversation(
                    conversationID: conversationID,
                )
                continue
            }
        }
    }
    
    private func executeResendMessageJob(
        _ job: Job,
        target: ResolvedJobTarget,
        deadline: ContinuousClock.Instant?,
    ) async throws {
        guard let originalMessageID = target.messageID, !originalMessageID.isEmpty,
              let recipientID = target.recipientID, !recipientID.isEmpty,
              let resendMessageID = target.resendMessageID, !resendMessageID.isEmpty,
              let message = try await userStore.messages.fetch(id: originalMessageID)
        else {
            try await userStore.jobs.delete(id: job.jobID)
            return
        }
        // Re-verify sender ownership, conversation binding, category, and recipient membership before resending.
        if let jobConversationID = target.conversationID, !jobConversationID.isEmpty,
           message.conversationID != jobConversationID
        {
            try await userStore.jobs.delete(id: job.jobID)
            return
        }
        guard message.userID == account.userID,
              let category = MessageCategory(rawValue: message.category),
              MessageCategory.supportedSignalContentCategories.contains(category)
        else {
            try await userStore.jobs.delete(id: job.jobID)
            return
        }
        var conversation = try await userStore.conversations.fetch(id: message.conversationID)
        if conversation?.status != ConversationStatus.success.rawValue {
            conversation = try await conversationSynchronizer.syncConversation(conversationID: message.conversationID)
        }
        guard conversation?.status == ConversationStatus.success.rawValue else {
            try await userStore.jobs.delete(id: job.jobID)
            return
        }
        
        for attempt in 0..<Self.maxChecksumRetryCount {
            try Task.checkCancellation()
            let expirations = try await userStore.messages.fetchExpireAt(messageIDs: [originalMessageID])
            if let expiresAt = expirations[originalMessageID], expiresAt <= Int64(Date().timeIntervalSince1970) {
                try await userStore.jobs.delete(id: job.jobID)
                return
            }
            guard let participant = try await userStore.participants.fetch(
                conversationID: message.conversationID,
                userID: recipientID,
            ),
                message.createdAt > participant.createdAt
            else {
                try await userStore.jobs.delete(id: job.jobID)
                return
            }
            // Resend SIGNAL_TRANSCRIPT as a plain JSON array, just like the initial send. Legacy iOS and
            // Android decode it directly. Android releases before that fix expect Base64 and keep it FAILED.
            let resendContent = try await Self.resolveOutgoingPayloadContent(
                message: message,
                storedData: nil,
                userStore: userStore,
            )
            guard var param = try await signalEncoder.encodeResend(
                message: message,
                content: resendContent,
                recipientID: recipientID,
                sessionID: target.sessionID,
                resendMessageID: resendMessageID,
                deadline: deadline,
            ) else {
                try await userStore.jobs.delete(id: job.jobID)
                return
            }
            let sessionIDs = try await userStore.participantSessions.fetchSessionIDs(
                conversationID: message.conversationID,
            )
            param.conversationChecksum = ConversationChecksumCalculator.checksum(sessionIDs: sessionIDs)
            let blazeMessage = BlazeMessage(
                id: UUID().uuidString.lowercased(),
                action: .createMessage,
                params: param,
            )
            let timeout = try MessagingDeadline.remainingTimeout(
                defaultTimeout: Self.rpcTimeout,
                deadline: deadline,
            )
            do {
                _ = try await webSocketClient.request(blazeMessage, timeout: timeout)
                try await userStore.jobs.delete(id: job.jobID)
                return
            } catch WebSocketClient.RequestError.response(let apiError)
                where apiError == .invalidConversationChecksum && attempt + 1 < Self.maxChecksumRetryCount
            {
                _ = try await conversationSynchronizer.syncConversation(
                    conversationID: message.conversationID,
                )
                continue
            }
        }
    }
    
    private func handleWebSocketFailure(
        _ error: WebSocketClient.RequestError,
        for job: Job,
        target: ResolvedJobTarget,
    ) async -> DrainStep {
        switch error {
        case .cancelled:
            return .stopLoop
        case .notConnected, .disconnected:
            return .waitReconnect
        case .timedOut, .sendFailed:
            return .retryLater
        case .framing:
            logger.warning(
                category: "SendPipeline",
                message: "Dropping unframable outgoing job",
                metadata: ["jobID": job.jobID],
            )
            await deletePermanentlyRejectedJob(job)
            return .processed
        case let .response(apiError):
            if apiError == .invalidConversationChecksum,
               let conversationID = target.conversationID, !conversationID.isEmpty
            {
                _ = try? await conversationSynchronizer.syncConversation(conversationID: conversationID)
                return .retryLater
            }
            if apiError == .forbidden
                || apiError == .invalidRequestBody
                || apiError == .invalidRequestData
                || apiError == .notFound
            {
                logger.warning(
                    category: "SendPipeline",
                    message: "Dropping server-rejected outgoing job",
                    metadata: [
                        "jobID": job.jobID,
                        "code": "\(apiError.code)",
                    ],
                )
                await deletePermanentlyRejectedJob(job)
                return .processed
            }
            return .retryLater
        }
    }
    
    /// Leaves the message status alone, because FAILED means the message can't be decrypted. The server
    /// also rejects a message it has already received, whose status comes with receipts later.
    private func deletePermanentlyRejectedJob(_ job: Job) async {
        guard !Task.isCancelled, lease.isActive else {
            return
        }
        do {
            try await userStore.jobs.delete(id: job.jobID)
        } catch {
            if !MessagingEngineError.isLifecycleInterruption(error) {
                logger.warning(
                    category: "SendPipeline",
                    message: "Failed to delete rejected outgoing job",
                    metadata: [
                        "jobID": job.jobID,
                        "error": "\(error)",
                    ],
                )
            }
        }
    }
    
    private func nextOutgoingJob(
        excludingConversations: Set<String>,
        excludingJobIDs: Set<String>,
    ) async throws -> (job: Job, target: ResolvedJobTarget)? {
        var previous: Job?
        repeat {
            try Task.checkCancellation()
            let jobs = try await userStore.jobs.outgoingJobs(after: previous, limit: 64)
            let candidates = jobs.compactMap { job -> (Job, ResolvedJobTarget)? in
                guard !excludingJobIDs.contains(job.jobID), let target = Self.resolveJobTarget(from: job) else {
                    return nil
                }
                return (job, target)
            }
            let messages = try await userStore.jobs.outgoingMessages(
                ids: candidates.compactMap { $0.1.messageID },
            )
            for (job, target) in candidates {
                let queuedCategory = target.storedParams?.category
                if job.action == Job.Action.sendMessage.rawValue,
                   queuedCategory == MessageCategory.messageRecall.rawValue
                    || queuedCategory == MessageCategory.messagePin.rawValue
                {
                    if let conversationID = target.conversationID,
                       !excludingConversations.contains(conversationID)
                    {
                        return (job, target)
                    }
                    continue
                }
                if job.action == Job.Action.resendMessage.rawValue {
                    let message = target.messageID.flatMap { messages[$0] }
                    let isSupportedResend = message.flatMap { MessageCategory(rawValue: $0.category) }.map {
                        MessageCategory.supportedSignalContentCategories.contains($0)
                    } ?? false
                    let isDeferred = message.map { excludingConversations.contains($0.conversationID) } ?? false
                    // If the message was deleted or recalled there is nothing to resend. Executing the job deletes it.
                    if !isSupportedResend || !isDeferred {
                        return (job, target)
                    }
                    continue
                }
                guard let id = target.messageID else {
                    continue
                }
                let message = messages[id]
                if job.action == Job.Action.sendMessage.rawValue,
                   let queuedCategory, MessageCategory.supportedOutgoingCategoryRawValues.contains(queuedCategory),
                   message == nil || message?.category == MessageCategory.messageRecall.rawValue
                {
                    return (job, target)
                }
                guard let message, MessageCategory.supportedOutgoingCategoryRawValues.contains(message.category),
                      !excludingConversations.contains(message.conversationID)
                else {
                    continue
                }
                // An ENCRYPTED_* job can be downgraded in place to its PLAIN_* equivalent.
                let downgraded = queuedCategory.flatMap(MessageCategory.init(rawValue:))?.plainFallback?.rawValue == message.category
                if job.blazeMessage == nil || queuedCategory == message.category || downgraded {
                    return (job, target)
                }
            }
            previous = jobs.last
        } while previous != nil
        return nil
    }
    
    private static func normalizeOutgoingTranscriptChildren(
        _ children: [TranscriptMessage],
        transcriptID: String,
        security: OutgoingTransportSecurity,
    ) -> [TranscriptMessage] {
        let targetPrefix = security.rawValue
        let isPlainTarget = security == .plain
        return children.map { raw in
            var child = raw
            child.transcriptID = transcriptID
            let originalCategory = child.category
            var categoryChanged = false
            if !isPlainTarget && originalCategory.hasPrefix("PLAIN_") {
                child.category = targetPrefix + "_" + originalCategory.dropFirst("PLAIN_".count)
                categoryChanged = true
            } else if isPlainTarget && originalCategory.hasPrefix("SIGNAL_") {
                child.category = targetPrefix + "_" + originalCategory.dropFirst("SIGNAL_".count)
                categoryChanged = true
            } else if isPlainTarget && originalCategory.hasPrefix("ENCRYPTED_") {
                child.category = targetPrefix + "_" + originalCategory.dropFirst("ENCRYPTED_".count)
                categoryChanged = true
            }
            if categoryChanged && MessageCategory.isMediaCategory(child.category) {
                child.mediaCreatedAt = nil
                child.content = nil
                child.mediaKey = nil
                child.mediaDigest = nil
            }
            return child
        }
    }
    
    static func resolveOutgoingPayloadContent(
        message: Message,
        storedData: String?,
        userStore: UserStore,
    ) async throws -> String {
        if let storedData, !storedData.isEmpty {
            let isSignalMessage = message.category.hasPrefix("SIGNAL_") && message.category != MessageCategory.signalKey.rawValue
            if isSignalMessage || ["_TEXT", "_POST", "_LOCATION", "_TRANSCRIPT"].contains(where: message.category.hasSuffix) {
                if let decoded = Data(base64URLEncoded: storedData),
                   let string = String(data: decoded, encoding: .utf8)
                {
                    return string
                }
            } else if let decoded = Data(base64URLEncoded: storedData) {
                return decoded.base64EncodedString()
            }
            return storedData
        }
        if message.category.hasSuffix("_TRANSCRIPT") {
            var children = try await userStore.transcriptMessages.fetch(transcriptID: message.messageID)
            for index in children.indices {
                children[index].mediaURL = nil
                children[index].mediaStatus = nil
            }
            let encoded = try JSONEncoder.default.encode(children)
            return String(decoding: encoded, as: UTF8.self)
        }
        if message.category.hasSuffix("_LIVE") {
            if let content = message.content, !content.isEmpty {
                if let decoded = Data(base64Encoded: content),
                   (try? JSONDecoder.default.decode(TransferLiveData.self, from: decoded)) != nil
                {
                    return content
                }
                return Data(content.utf8).base64EncodedString()
            }
            let live = TransferLiveData(
                width: message.mediaWidth ?? 0,
                height: message.mediaHeight ?? 0,
                thumbURL: message.thumbURL ?? "",
                url: message.mediaURL ?? "",
                isShareable: true,
            )
            return try JSONEncoder.default.encode(live).base64EncodedString()
        }
        if MessageCategory.isMediaCategory(message.category) {
            if let content = message.content, !content.isEmpty {
                if let decoded = Data(base64Encoded: content),
                   (try? JSONDecoder.default.decode(TransferAttachmentData.self, from: decoded)) != nil
                {
                    return content
                }
                if let extra = AttachmentExtra.decode(from: content) {
                    let transfer = TransferAttachmentData(
                        key: message.mediaKey,
                        digest: message.mediaDigest,
                        attachmentID: extra.attachmentID,
                        mimeType: message.mediaMimeType ?? "",
                        width: message.mediaWidth,
                        height: message.mediaHeight,
                        size: message.mediaSize ?? 0,
                        thumbnail: message.thumbImage,
                        name: message.name,
                        duration: message.mediaDuration,
                        waveform: message.mediaWaveform,
                        caption: message.caption,
                        createdAt: extra.createdAt,
                        isShareable: extra.isShareable ?? true,
                    )
                    return try JSONEncoder.default.encode(transfer).base64EncodedString()
                }
                return content
            }
        }
        if let content = message.content, !content.isEmpty {
            return content
        }
        if message.category.hasSuffix("_STICKER"), let stickerID = message.stickerID, !stickerID.isEmpty {
            return try JSONEncoder.default.encode(TransferStickerData(stickerID: stickerID)).base64EncodedString()
        }
        if message.category.hasSuffix("_CONTACT"), let sharedUserID = message.sharedUserID, !sharedUserID.isEmpty {
            return try JSONEncoder.default.encode(TransferContactData(userID: sharedUserID)).base64EncodedString()
        }
        return ""
    }
    
    private static func resolveJobTarget(from job: Job) -> ResolvedJobTarget? {
        let decodedParams: BlazeMessageParam?
        if let blazeData = job.blazeMessage {
            guard let blaze = try? JSONDecoder.default.decode(
                BlazeMessage.self,
                from: blazeData,
            ),
                  blaze.action == BlazeMessage.Action.createMessage.rawValue,
                  let params = blaze.params
            else {
                return nil
            }
            decodedParams = params
        } else {
            decodedParams = nil
        }
        
        let messageID: String?
        if let stored = decodedParams?.messageID, !stored.isEmpty {
            messageID = stored
        } else if let direct = job.messageID, !direct.isEmpty {
            messageID = direct
        } else {
            messageID = nil
        }
        
        let conversationID: String?
        if let direct = job.conversationID, !direct.isEmpty {
            conversationID = direct
        } else if let legacy = decodedParams?.conversationID, !legacy.isEmpty {
            conversationID = legacy
        } else {
            conversationID = nil
        }
        
        let recipientID: String?
        if let direct = job.userID, !direct.isEmpty {
            recipientID = direct
        } else if let legacy = decodedParams?.recipientID, !legacy.isEmpty {
            recipientID = legacy
        } else {
            recipientID = nil
        }
        
        let sessionID: String?
        if let direct = job.sessionID, !direct.isEmpty {
            sessionID = direct
        } else if let legacy = decodedParams?.sessionID, !legacy.isEmpty {
            sessionID = legacy
        } else {
            sessionID = job.sessionID ?? decodedParams?.sessionID
        }
        
        return ResolvedJobTarget(
            messageID: messageID,
            conversationID: conversationID,
            recipientID: recipientID,
            sessionID: sessionID,
            storedParams: decodedParams,
            resendMessageID: job.resendMessageID,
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
