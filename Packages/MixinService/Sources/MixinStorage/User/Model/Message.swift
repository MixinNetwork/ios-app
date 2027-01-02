import Foundation
import GRDB

public struct Message: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "messages"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public var messageID: String
    public var conversationID: String
    public var userID: String
    public var category: String
    public var content: String?
    public var mediaURL: String?
    public var mediaMimeType: String?
    public var mediaSize: Int64?
    public var mediaDuration: Int64?
    public var mediaWidth: Int?
    public var mediaHeight: Int?
    public var mediaHash: String?
    public var mediaKey: Data?
    public var mediaDigest: Data?
    public var mediaStatus: String?
    public var mediaWaveform: Data?
    public var thumbImage: String?
    public var thumbURL: String?
    public var status: String
    public var action: String?
    public var participantID: String?
    public var snapshotID: String?
    public var name: String?
    public var stickerID: String?
    public var sharedUserID: String?
    public var quoteMessageID: String?
    public var quoteContent: Data?
    public var createdAt: String
    public var albumID: String?
    public var caption: String?
    
    public init(
        messageID: String,
        conversationID: String,
        userID: String,
        category: String,
        content: String?,
        mediaURL: String?,
        mediaMimeType: String?,
        mediaSize: Int64?,
        mediaDuration: Int64?,
        mediaWidth: Int?,
        mediaHeight: Int?,
        mediaHash: String?,
        mediaKey: Data?,
        mediaDigest: Data?,
        mediaStatus: String?,
        mediaWaveform: Data?,
        thumbImage: String?,
        thumbURL: String?,
        status: String,
        action: String?,
        participantID: String?,
        snapshotID: String?,
        name: String?,
        stickerID: String?,
        sharedUserID: String?,
        quoteMessageID: String?,
        quoteContent: Data?,
        createdAt: String,
        albumID: String?,
        caption: String?,
    ) {
        self.messageID = messageID
        self.conversationID = conversationID
        self.userID = userID
        self.category = category
        self.content = content
        self.mediaURL = mediaURL
        self.mediaMimeType = mediaMimeType
        self.mediaSize = mediaSize
        self.mediaDuration = mediaDuration
        self.mediaWidth = mediaWidth
        self.mediaHeight = mediaHeight
        self.mediaHash = mediaHash
        self.mediaKey = mediaKey
        self.mediaDigest = mediaDigest
        self.mediaStatus = mediaStatus
        self.mediaWaveform = mediaWaveform
        self.thumbImage = thumbImage
        self.thumbURL = thumbURL
        self.status = status
        self.action = action
        self.participantID = participantID
        self.snapshotID = snapshotID
        self.name = name
        self.stickerID = stickerID
        self.sharedUserID = sharedUserID
        self.quoteMessageID = quoteMessageID
        self.quoteContent = quoteContent
        self.createdAt = createdAt
        self.albumID = albumID
        self.caption = caption
    }
    
    public enum CodingKeys: String, CodingKey {
        case messageID = "id"
        case conversationID = "conversation_id"
        case userID = "user_id"
        case category
        case content
        case mediaURL = "media_url"
        case mediaMimeType = "media_mime_type"
        case mediaSize = "media_size"
        case mediaDuration = "media_duration"
        case mediaWidth = "media_width"
        case mediaHeight = "media_height"
        case mediaHash = "media_hash"
        case mediaKey = "media_key"
        case mediaDigest = "media_digest"
        case mediaStatus = "media_status"
        case mediaWaveform = "media_waveform"
        case thumbImage = "thumb_image"
        case thumbURL = "thumb_url"
        case status
        case action
        case participantID = "participant_id"
        case snapshotID = "snapshot_id"
        case name
        case stickerID = "sticker_id"
        case sharedUserID = "shared_user_id"
        case quoteMessageID = "quote_message_id"
        case quoteContent = "quote_content"
        case createdAt = "created_at"
        case albumID = "album_id"
        case caption
    }
    
}
