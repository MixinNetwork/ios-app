import MixinClient
import MixinFoundation
import UIKit
import MessagingEngine

struct GalleryItem: Equatable {
    
    enum Category {
        case image
        case video
        case live
    }
    
    enum Thumbnail {
        case url(URL)
        case image(UIImage)
        case none
    }
    
    private static let imageCategories: [String] = [
        MessageCategory.signalImage.rawValue,
        MessageCategory.plainImage.rawValue,
        MessageCategory.encryptedImage.rawValue
    ]
    private static let videoCategories: [String] = [
        MessageCategory.signalVideo.rawValue,
        MessageCategory.plainVideo.rawValue,
        MessageCategory.encryptedVideo.rawValue
    ]
    private static let streamCategories: [String] = [
        MessageCategory.signalLive.rawValue,
        MessageCategory.plainLive.rawValue,
        MessageCategory.encryptedLive.rawValue
    ]
    
    let transcriptId: String?
    let category: Category
    let conversationId: String
    let messageId: String
    let url: URL?
    let size: CGSize
    let thumbnail: Thumbnail
    let mediaMimeType: String?
    let mediaDuration: Int64
    let createdAt: String
    let shouldLayoutAsArticle: Bool
    var mediaStatus: MediaStatus?
    
    init?(
        transcriptId: String?,
        conversationId: String,
        messageId: String,
        category: String,
        mediaUrl: String?,
        mediaMimeType: String?,
        mediaWidth: Int?,
        mediaHeight: Int?,
        mediaStatus: String?,
        mediaDuration: Int64?,
        thumbImage: String?,
        thumbUrl: String?,
        createdAt: String,
        attachments: AttachmentStorageLocation,
    ) {
        self.transcriptId = transcriptId
        self.conversationId = conversationId
        if GalleryItem.imageCategories.contains(category) {
            self.category = .image
            if let mediaUrl = mediaUrl {
                if let tid = transcriptId {
                    self.url = attachments.transcriptFileURL(transcriptID: tid, filename: mediaUrl)
                } else {
                    self.url = attachments.fileURL(for: .photos, filename: mediaUrl)
                }
            } else {
                self.url = nil
            }
        } else if GalleryItem.videoCategories.contains(category) {
            self.category = .video
            if let mediaUrl = mediaUrl {
                if let tid = transcriptId {
                    self.url = attachments.transcriptFileURL(transcriptID: tid, filename: mediaUrl)
                } else {
                    self.url = attachments.fileURL(for: .videos, filename: mediaUrl)
                }
            } else {
                self.url = nil
            }
        } else if GalleryItem.streamCategories.contains(category) {
            if let mediaUrl = mediaUrl, let url = URL(string: mediaUrl) {
                self.url = url
            } else {
                return nil
            }
            self.category = .live
        } else {
            return nil
        }
        self.mediaMimeType = mediaMimeType
        self.messageId = messageId
        let width = max(1, mediaWidth ?? 1)
        let height = max(1, mediaHeight ?? 1)
        self.size = CGSize(width: width, height: height)
        if let thumbUrl = thumbUrl, let url = URL(string: thumbUrl) {
            self.thumbnail = .url(url)
        } else if self.category == .video, let videoFilename = mediaUrl {
            let coverUrl: URL?
            if let tid = transcriptId {
                coverUrl = attachments.transcriptVideoThumbnailURL(transcriptID: tid, videoFilename: videoFilename)
            } else {
                coverUrl = attachments.videoThumbnailURL(videoFilename: videoFilename)
            }
            self.thumbnail = coverUrl.map(Thumbnail.url) ?? .none
        } else if let image = UIImage(thumbnailString: thumbImage) {
            self.thumbnail = .image(image)
        } else {
            self.thumbnail = .none
        }
        self.createdAt = createdAt
        self.shouldLayoutAsArticle = imageWithRatioMaybeAnArticle(size)
        self.mediaStatus = MediaStatus(rawValue: mediaStatus ?? "")
        self.mediaDuration = mediaDuration ?? 0
    }
    
    init?(transcriptId: String?, message m: MessageItem, attachments: AttachmentStorageLocation) {
        self.init(transcriptId: transcriptId,
                  conversationId: m.conversationId,
                  messageId: m.messageId,
                  category: m.category,
                  mediaUrl: m.mediaUrl,
                  mediaMimeType: m.mediaMimeType,
                  mediaWidth: m.mediaWidth,
                  mediaHeight: m.mediaHeight,
                  mediaStatus: m.mediaStatus,
                  mediaDuration: m.mediaDuration,
                  thumbImage: m.thumbImage,
                  thumbUrl: m.thumbUrl,
                  createdAt: m.createdAt,
                  attachments: attachments)
    }
    
    init?(viewModel v: MessageViewModel) {
        guard let client = v.client else {
            return nil
        }
        self.init(
            transcriptId: (v as? AttachmentLoadingViewModel)?.transcriptId,
            message: v.message,
            attachments: client.attachments,
        )
    }
    
    static func load(
        client: MixinClient,
        conversationID: String,
        location: GalleryItem?,
        count: Int,
    ) async -> [GalleryItem] {
        let messages = try? await client.messages.fetchGalleryItems(
            conversationID: conversationID,
            userID: client.userID,
            anchorID: location?.messageId,
            count: count,
        )
        return messages?.compactMap {
            GalleryItem(transcriptId: nil, message: $0, attachments: client.attachments)
        } ?? []
    }
    
    static func ==(lhs: GalleryItem, rhs: GalleryItem) -> Bool {
        return lhs.messageId == rhs.messageId
    }
    
}
