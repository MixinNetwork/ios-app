import Foundation

public struct NotificationPayload: Sendable, Equatable {
    
    public let message: Message
    public let conversation: Conversation?
    public let sender: User?
    public let representativeOwner: User?
    public let showPreview: Bool
    public let mentions: [String: String]
    public let unreadCount: Int
    
    public init(
        message: Message,
        conversation: Conversation?,
        sender: User?,
        representativeOwner: User?,
        showPreview: Bool,
        mentions: [String: String],
        unreadCount: Int,
    ) {
        self.message = message
        self.conversation = conversation
        self.sender = sender
        self.representativeOwner = representativeOwner
        self.showPreview = showPreview
        self.mentions = mentions
        self.unreadCount = unreadCount
    }
    
}

public enum NotificationOutcome: Sendable, Equatable {
    case contentReady(NotificationPayload)
    case noNewMessage(unreadCount: Int)
    case degraded(ExtensionDegradedReason)
}

public enum ExtensionSessionOutcome<Value: Sendable>: Sendable {
    case completed(Value)
    case degraded(ExtensionDegradedReason)
}

public final class NotificationSession: Sendable {
    
    public let account: Account
    public let messaging: MessagingEngine
    public let userStore: UserStore
    public let attachments: AttachmentStorageLocation
    public let attachmentPreviews: (any AttachmentPreviewProvider)?
    public let logs: MixinLoggers
    
    let userDefaults: AccountUserDefaults
    
    private let lease: ExclusiveLease
    
    public var isActive: Bool {
        lease.isActive
    }
    
    init(runtime: SignedInRuntime, attachmentPreviews: (any AttachmentPreviewProvider)?) {
        self.attachmentPreviews = attachmentPreviews
        self.account = runtime.account
        self.userDefaults = runtime.userDefaults
        self.lease = runtime.lease
        self.messaging = runtime.messaging
        self.userStore = runtime.storage.userStore
        self.attachments = runtime.attachments
        self.logs = MixinLoggers(fileLogSink: runtime.fileLogSink)
    }
    
    public func unreadMessageCountWithoutMuted() async throws(StorageError) -> Int {
        try await userStore.conversations.unreadMessageCountWithoutMuted()
    }
    
}
