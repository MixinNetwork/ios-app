import Foundation
import MessagingEngine
import MixinFoundation

extension MessageItem {
    
    public func audioFileURL(in attachments: AttachmentStorageLocation, transcriptID: String?) -> URL? {
        guard let mediaUrl else {
            return nil
        }
        if let transcriptID {
            return attachments.transcriptFileURL(transcriptID: transcriptID, filename: mediaUrl)
        }
        return attachments.fileURL(for: .audios, filename: mediaUrl)
    }
    
    public var isAudioReadyForPlayback: Bool {
        category.hasSuffix("_AUDIO")
            && (mediaStatus == MediaStatus.done.rawValue || mediaStatus == MediaStatus.read.rawValue)
    }
    
    public func shouldMarkAudioRead(userID: String, transcriptID: String?) -> Bool {
        transcriptID == nil && userId != userID && mediaStatus != MediaStatus.read.rawValue
    }
    
    /// Static lists and SharedMedia supply the next item in their own display order.
    public func audioAttachmentToPreload(transcriptID: String?) -> AttachmentID? {
        guard category.hasSuffix("_AUDIO"),
              mediaStatus == MediaStatus.pending.rawValue || mediaStatus == MediaStatus.canceled.rawValue else {
            return nil
        }
        return AttachmentID(transcriptID: transcriptID, messageID: messageId)
    }
    
}
