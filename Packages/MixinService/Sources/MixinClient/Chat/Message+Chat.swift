import Foundation
import MixinStorage
import MessagingEngine

extension Message {
    
    public init(
        messageID: String,
        conversationID: String,
        userID: String,
        category: String,
        content: String?,
        createdAt: String,
    ) {
        self.init(
            messageID: messageID,
            conversationID: conversationID,
            userID: userID,
            category: category,
            content: content,
            mediaURL: nil,
            mediaMimeType: nil,
            mediaSize: nil,
            mediaDuration: nil,
            mediaWidth: nil,
            mediaHeight: nil,
            mediaHash: nil,
            mediaKey: nil,
            mediaDigest: nil,
            mediaStatus: nil,
            mediaWaveform: nil,
            thumbImage: nil,
            thumbURL: nil,
            status: MessageStatus.sending.rawValue,
            action: nil,
            participantID: nil,
            snapshotID: nil,
            name: nil,
            stickerID: nil,
            sharedUserID: nil,
            quoteMessageID: nil,
            quoteContent: nil,
            createdAt: createdAt,
            albumID: nil,
            caption: nil,
        )
    }
    
    public init(item: MessageItem) {
        self.init(
            messageID: item.messageId,
            conversationID: item.conversationId,
            userID: item.userId,
            category: item.category,
            content: item.content,
            mediaURL: item.mediaUrl,
            mediaMimeType: item.mediaMimeType,
            mediaSize: item.mediaSize,
            mediaDuration: item.mediaDuration,
            mediaWidth: item.mediaWidth,
            mediaHeight: item.mediaHeight,
            mediaHash: item.mediaHash,
            mediaKey: item.mediaKey,
            mediaDigest: item.mediaDigest,
            mediaStatus: item.mediaStatus,
            mediaWaveform: item.mediaWaveform,
            thumbImage: item.thumbImage,
            thumbURL: item.thumbUrl,
            status: item.status,
            action: item.actionName,
            participantID: item.participantId,
            snapshotID: item.snapshotId,
            name: item.name,
            stickerID: item.stickerId,
            sharedUserID: item.sharedUserId,
            quoteMessageID: item.quoteMessageId,
            quoteContent: item.quoteContent,
            createdAt: item.createdAt,
            albumID: item.albumId,
            caption: item.caption,
        )
    }
    
}
