import Foundation
import GRDB

public struct TranscriptMessage: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "transcript_messages"
    
    public var transcriptID: String
    public var messageID: String
    public var userID: String?
    public var userFullName: String?
    public var category: String
    public var createdAt: String
    public var content: String?
    public var mediaURL: String?
    public var mediaName: String?
    public var mediaSize: Int64?
    public var mediaWidth: Int?
    public var mediaHeight: Int?
    public var mediaMimeType: String?
    public var mediaDuration: Int64?
    public var mediaStatus: String?
    public var mediaWaveform: Data?
    public var thumbImage: String?
    public var thumbURL: String?
    public var mediaKey: Data?
    public var mediaDigest: Data?
    public var mediaCreatedAt: String?
    public var stickerID: String?
    public var sharedUserID: String?
    public var mentions: String?
    public var quoteID: String?
    public var quoteContent: String?
    public var caption: String?
    
    public init(
        transcriptID: String,
        messageID: String,
        userID: String?,
        userFullName: String?,
        category: String,
        createdAt: String,
        content: String?,
        mediaURL: String?,
        mediaName: String?,
        mediaSize: Int64?,
        mediaWidth: Int?,
        mediaHeight: Int?,
        mediaMimeType: String?,
        mediaDuration: Int64?,
        mediaStatus: String?,
        mediaWaveform: Data?,
        thumbImage: String?,
        thumbURL: String?,
        mediaKey: Data?,
        mediaDigest: Data?,
        mediaCreatedAt: String?,
        stickerID: String?,
        sharedUserID: String?,
        mentions: String?,
        quoteID: String?,
        quoteContent: String?,
        caption: String?,
    ) {
        self.transcriptID = transcriptID
        self.messageID = messageID
        self.userID = userID
        self.userFullName = userFullName
        self.category = category
        self.createdAt = createdAt
        self.content = content
        self.mediaURL = mediaURL
        self.mediaName = mediaName
        self.mediaSize = mediaSize
        self.mediaWidth = mediaWidth
        self.mediaHeight = mediaHeight
        self.mediaMimeType = mediaMimeType
        self.mediaDuration = mediaDuration
        self.mediaStatus = mediaStatus
        self.mediaWaveform = mediaWaveform
        self.thumbImage = thumbImage
        self.thumbURL = thumbURL
        self.mediaKey = mediaKey
        self.mediaDigest = mediaDigest
        self.mediaCreatedAt = mediaCreatedAt
        self.stickerID = stickerID
        self.sharedUserID = sharedUserID
        self.mentions = mentions
        self.quoteID = quoteID
        self.quoteContent = quoteContent
        self.caption = caption
    }
    
    public enum CodingKeys: String, CodingKey {
        case transcriptID = "transcript_id"
        case messageID = "message_id"
        case userID = "user_id"
        case userFullName = "user_full_name"
        case category
        case createdAt = "created_at"
        case content
        case mediaURL = "media_url"
        case mediaName = "media_name"
        case mediaSize = "media_size"
        case mediaWidth = "media_width"
        case mediaHeight = "media_height"
        case mediaMimeType = "media_mime_type"
        case mediaDuration = "media_duration"
        case mediaStatus = "media_status"
        case mediaWaveform = "media_waveform"
        case thumbImage = "thumb_image"
        case thumbURL = "thumb_url"
        case mediaKey = "media_key"
        case mediaDigest = "media_digest"
        case mediaCreatedAt = "media_created_at"
        case stickerID = "sticker_id"
        case sharedUserID = "shared_user_id"
        case mentions
        case quoteID = "quote_id"
        case quoteContent = "quote_content"
        case caption
    }
    
}
