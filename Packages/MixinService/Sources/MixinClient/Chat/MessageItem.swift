import Foundation
import MixinFoundation
import GRDB

public final class MessageItem {
    
    public var messageId: String
    public var conversationId: String
    public var userId: String
    public var category: String
    public var content: String?
    public var mediaUrl: String?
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
    public var mediaLocalIdentifier: String?
    public var thumbImage: String?
    public var thumbUrl: String?
    public var status: String
    public var participantId: String?
    public var snapshotId: String?
    public var name: String?
    public var stickerId: String?
    public var createdAt: String
    
    public var actionName: String?
    
    public var userFullName: String?
    public var userIdentityNumber: String?
    public var userAvatarUrl: String?
    public var userMembership: User.Membership?
    public var appId: String?
    
    public var tokenIcon: String?
    public var tokenName: String?
    public var tokenSymbol: String?
    public var tokenCollectionHash: String?
    public var snapshotAmount: String?
    public var snapshotAssetId: String?
    public var snapshotType: String?
    public var snapshotMemo: String?
    
    public var participantFullName: String?
    public var participantUserId: String?
    
    public var assetUrl: String?
    public var assetType: String?
    
    public var assetWidth: Int?
    public var assetHeight: Int?
    public var assetCategory: String?
    
    public var sharedUserId: String?
    public var sharedUserFullName: String?
    public var sharedUserIdentityNumber: String?
    public var sharedUserAvatarUrl: String?
    public var sharedUserAppId: String?
    public var sharedUserIsVerified: Bool?
    public var sharedUserMembership: User.Membership?
    
    public var quoteMessageId: String?
    public var quoteContent: Data?
    
    public var mentionsJson: Data?
    public var hasMentionRead: Bool?
    
    public var isPinned: Bool?
    
    public var isStickerAdded: Bool?
    public var albumId: String?
    public var caption: String?
    
    public var expireIn: Int64?
    
    public lazy var appButtons: [AppButtonData]? = {
        guard category == MessageCategory.appButtonGroup.rawValue, let content = content, let data = Data(base64Encoded: content) else {
            return nil
        }
        return try? JSONDecoder.default.decode([AppButtonData].self, from: data)
    }()
    
    public lazy var appCard: AppCardData? = {
        guard category == MessageCategory.appCard.rawValue, let content = content, let data = Data(base64Encoded: content) else {
            return nil
        }
        return try? JSONDecoder.default.decode(AppCardData.self, from: data)
    }()
    
    public lazy var mentions: [String: String]? = {
        guard let json = mentionsJson else {
            return nil
        }
        return try? JSONDecoder.default.decode([String: String].self, from: json)
    }()
    
    public lazy var mentionedFullnameReplacedContent = makeMentionedFullnameReplacedContent()
    public lazy var mentionedFullnameReplacedCaption = makeMentionedFullnameReplacedCaption()
    public lazy var markdownControlCodeRemovedContent = makeMarkdownControlCodeRemovedContent()
    
    public lazy var location: Location? = {
        guard category.hasSuffix("_LOCATION") else {
            return nil
        }
        guard let content = content, let json = content.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder.default.decode(Location.self, from: json)
    }()
    
    public lazy var live: TransferLiveData? = {
        guard category.hasSuffix("_LIVE"), let data = content?.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder.default.decode(TransferLiveData.self, from: data)
    }()
    
    public lazy var isShareable: Bool = {
        guard let content, let extra = AttachmentExtra.decode(from: content) else {
            return true
        }
        return extra.isShareable ?? true
    }()
    
    public lazy var inscription: InscriptionItem? = {
        guard let content else {
            return nil
        }
        return try? JSONDecoder.default.decode(InscriptionItem.self, from: Data(content.utf8))
    }()
    
    public private(set) lazy var formattedSnapshotMemo: String? = {
        guard let memo = snapshotMemo else {
            return nil
        }
        if let data = Data(hexEncodedString: memo), let utf8Decoded = String(data: data, encoding: .utf8) {
            return utf8Decoded
        } else {
            return memo
        }
    }()
    
    public var isExpiredMessage: Bool {
        expireIn != nil
    }
    
    public init(
        messageId: String,
        conversationId: String,
        userId: String,
        category: String,
        content: String?,
        status: String,
        createdAt: String,
    ) {
        self.messageId = messageId
        self.conversationId = conversationId
        self.userId = userId
        self.category = category
        self.content = content
        self.status = status
        self.createdAt = createdAt
    }
    
    public convenience init(category: String, conversationId: String, createdAt: String) {
        self.init(
            messageId: UUID().uuidString.lowercased(),
            conversationId: conversationId,
            userId: "",
            category: category,
            content: nil,
            status: MessageStatus.sending.rawValue,
            createdAt: createdAt,
        )
    }
    
}

extension MessageItem: Codable, FetchableRecord {
    
    public enum CodingKeys: String, CodingKey, CaseIterable {
        
        case messageId = "id"
        case conversationId = "conversation_id"
        case userId = "user_id"
        case category
        case content
        case mediaUrl = "media_url"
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
        case thumbUrl = "thumb_url"
        case status
        case participantId = "participant_id"
        case snapshotId = "snapshot_id"
        case name
        case stickerId = "sticker_id"
        case createdAt = "created_at"
        
        case userFullName
        case userIdentityNumber
        case userAvatarUrl
        case userMembership
        case appId
        
        case participantFullName
        case participantUserId
        
        case tokenIcon = "token_icon"
        case tokenName = "token_name"
        case tokenSymbol = "token_symbol"
        case tokenCollectionHash = "token_collection_hash"
        case snapshotAmount = "snapshot_amount"
        case snapshotAssetId = "snapshot_asset_id"
        case snapshotType = "snapshot_type"
        case snapshotMemo = "snapshot_memo"
        
        case assetWidth
        case assetHeight
        case assetUrl
        case assetType
        case assetCategory
        
        case actionName
        
        case sharedUserId
        case sharedUserFullName
        case sharedUserIdentityNumber
        case sharedUserAvatarUrl
        case sharedUserAppId
        case sharedUserIsVerified
        case sharedUserMembership
        
        case quoteMessageId = "quote_message_id"
        case quoteContent = "quote_content"
        
        case mentionsJson = "mentions"
        case hasMentionRead
        
        case isPinned = "pinned"
        
        case isStickerAdded
        case albumId = "album_id"
        
        case expireIn = "expire_in"
        case caption
    }
    
}

extension MessageItem: MarkdownControlCodeRemovable {
    
    var contentBeforeRemovingMarkdownControlCode: String? {
        content
    }
    
    var isPostContent: Bool {
        category.hasSuffix("_POST")
    }
    
}

extension MessageItem: MentionedFullnameReplaceable {
    
    public var contentBeforeReplacingMentionedFullname: String? {
        content
    }
    
    public func makeMentionedFullnameReplacedCaption() -> String {
        guard let caption else {
            return ""
        }
        var replaced = caption
        for mention in sortedMentions {
            let target = "\(Mention.prefix)\(mention.key)"
            let replacement = "\(Mention.prefix)\(mention.value)"
            replaced = replaced.replacingOccurrences(of: target, with: replacement)
        }
        return replaced
    }
    
}

extension MessageItem {
    
    public var isExtensionMessage: Bool {
        return category == MessageCategory.extUnread.rawValue || category == MessageCategory.extEncryption.rawValue
    }
    
    public var isSystemMessage: Bool {
        category == MessageCategory.systemConversation.rawValue
            || category.hasPrefix("KRAKEN_")
            || category == MessageCategory.messagePin.rawValue
    }
    
    public var userIsBot: Bool {
        return !(appId?.isEmpty ?? true)
    }
    
    public var assetTypeIsJSON: Bool {
        if let type = assetType?.uppercased() {
            return type == "JSON"
        } else {
            return false
        }
    }
    
    public var isListPlayable: Bool {
        ["audio/mpeg", "audio/mp3"].contains(mediaMimeType)
    }
    
}
