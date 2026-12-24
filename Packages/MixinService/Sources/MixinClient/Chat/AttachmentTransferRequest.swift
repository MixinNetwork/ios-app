import MessagingEngine
import MixinFoundation

public struct AttachmentTransferRequest: Sendable {
    
    public let id: AttachmentID
    public let isUpload: Bool
    public let directory: AttachmentStorageDirectory?
    public let status: MediaStatus?
    
    public init(message: MessageItem, transcriptID: String?, userID: String) {
        id = AttachmentID(transcriptID: transcriptID, messageID: message.messageId)
        directory = AttachmentStorageDirectory(messageCategory: message.category)
        status = message.mediaStatus.flatMap(MediaStatus.init(rawValue:))
        isUpload = transcriptID == nil && message.userId == userID
            && (message.mediaUrl != nil || message.mediaLocalIdentifier != nil)
    }
    
    public init(id: AttachmentID, directory: AttachmentStorageDirectory, status: MediaStatus?) {
        self.id = id
        self.directory = directory
        self.status = status
        self.isUpload = false
    }
    
    public func canStart(userInitiated: Bool, automaticDownloadAllowed: Bool) -> Bool {
        if userInitiated {
            return status == .pending || status == .canceled
        }
        return status == .pending && automaticDownloadAllowed && (!isUpload || directory == .audios)
    }
    
}
