import Foundation
import MixinStorage
import MessagingEngine

extension TranscriptMessage {
    
    public init(transcriptID: String, mediaURL: String?, thumbImage: String?, item: MessageItem) {
        let content: String?
        var mediaCreatedAt: String?
        switch MessageCategory(rawValue: item.category) {
        case .appCard:
            content = AppCardContentConverter.generalAppCard(from: item.content)
        case .signalVideo, .plainVideo, .encryptedVideo, .signalImage, .plainImage, .encryptedImage:
            let raw = item.content ?? ""
            let data = Data(base64Encoded: raw) ?? Data(raw.utf8)
            let attachment = try? JSONDecoder.default.decode(TransferAttachmentData.self, from: data)
            content = attachment?.attachmentID ?? item.content
            mediaCreatedAt = attachment?.createdAt
        default:
            content = item.content
        }
        self.init(
            transcriptID: transcriptID,
            messageID: item.messageId,
            userID: item.userId,
            userFullName: item.userFullName,
            category: item.category,
            createdAt: item.createdAt,
            content: content,
            mediaURL: mediaURL ?? item.assetUrl,
            mediaName: item.name,
            mediaSize: item.mediaSize,
            mediaWidth: item.mediaWidth ?? item.assetWidth,
            mediaHeight: item.mediaHeight ?? item.assetHeight,
            mediaMimeType: item.mediaMimeType,
            mediaDuration: item.mediaDuration,
            mediaStatus: item.mediaStatus,
            mediaWaveform: item.mediaWaveform,
            thumbImage: thumbImage,
            thumbURL: item.thumbUrl,
            mediaKey: item.mediaKey,
            mediaDigest: item.mediaDigest,
            mediaCreatedAt: mediaCreatedAt,
            stickerID: item.stickerId,
            sharedUserID: item.sharedUserId,
            mentions: MentionConverter.generalMention(from: item.mentionsJson),
            quoteID: item.quoteMessageId,
            quoteContent: QuoteContentConverter.generalQuoteContent(from: item.quoteContent),
            caption: item.caption,
        )
    }
    
}
