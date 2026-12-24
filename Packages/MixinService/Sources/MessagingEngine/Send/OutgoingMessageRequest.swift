import Foundation
import MixinStorage

public enum OutgoingTransportSecurity: String, Sendable, Equatable {
    case plain = "PLAIN"
    case signal = "SIGNAL"
    case encrypted = "ENCRYPTED"
}

public struct OutgoingAttachmentDraft: Sendable, Equatable, Codable {
    
    public let mediaURL: String
    public let mimeType: String
    public let size: Int64
    public let width: Int?
    public let height: Int?
    public let duration: Int64?
    public let waveform: Data?
    public let thumbnail: String?
    public let name: String?
    public let caption: String?
    public let existingAttachment: AttachmentExtra?
    public let existingMediaKey: Data?
    public let existingMediaDigest: Data?
    
    public init(
        mediaURL: String,
        mimeType: String,
        size: Int64,
        width: Int?,
        height: Int?,
        duration: Int64?,
        waveform: Data?,
        thumbnail: String?,
        name: String?,
        caption: String?,
        existingAttachment: AttachmentExtra?,
        existingMediaKey: Data?,
        existingMediaDigest: Data?,
    ) {
        self.mediaURL = mediaURL
        self.mimeType = mimeType
        self.size = size
        self.width = width
        self.height = height
        self.duration = duration
        self.waveform = waveform
        self.thumbnail = thumbnail
        self.name = name
        self.caption = caption
        self.existingAttachment = existingAttachment
        self.existingMediaKey = existingMediaKey
        self.existingMediaDigest = existingMediaDigest
    }
    
}

public enum OutgoingMessagePayload: Sendable, Equatable {
    
    case text(String, security: OutgoingTransportSecurity)
    case post(String, security: OutgoingTransportSecurity)
    case sticker(stickerID: String, assetURL: String?, security: OutgoingTransportSecurity)
    case contact(userID: String, security: OutgoingTransportSecurity)
    case location(LocationPayload, security: OutgoingTransportSecurity)
    case appCard(AppCardPayload)
    case image(OutgoingAttachmentDraft, security: OutgoingTransportSecurity)
    case video(OutgoingAttachmentDraft, security: OutgoingTransportSecurity)
    case audio(OutgoingAttachmentDraft, security: OutgoingTransportSecurity)
    case data(OutgoingAttachmentDraft, security: OutgoingTransportSecurity)
    case live(TransferLiveData, security: OutgoingTransportSecurity)
    case transcript([TranscriptMessage], security: OutgoingTransportSecurity)
    
    var initialCategory: MessageCategory {
        switch self {
        case let .text(_, security):
            switch security {
            case .plain: .plainText
            case .signal: .signalText
            case .encrypted: .encryptedText
            }
        case let .post(_, security):
            switch security {
            case .plain: .plainPost
            case .signal: .signalPost
            case .encrypted: .encryptedPost
            }
        case let .sticker(_, _, security):
            switch security {
            case .plain: .plainSticker
            case .signal: .signalSticker
            case .encrypted: .encryptedSticker
            }
        case let .contact(_, security):
            switch security {
            case .plain: .plainContact
            case .signal: .signalContact
            case .encrypted: .encryptedContact
            }
        case let .location(_, security):
            switch security {
            case .plain: .plainLocation
            case .signal: .signalLocation
            case .encrypted: .encryptedLocation
            }
        case .appCard:
            .appCard
        case let .image(_, security):
            switch security {
            case .plain: .plainImage
            case .signal: .signalImage
            case .encrypted: .encryptedImage
            }
        case let .video(_, security):
            switch security {
            case .plain: .plainVideo
            case .signal: .signalVideo
            case .encrypted: .encryptedVideo
            }
        case let .audio(_, security):
            switch security {
            case .plain: .plainAudio
            case .signal: .signalAudio
            case .encrypted: .encryptedAudio
            }
        case let .data(_, security):
            switch security {
            case .plain: .plainData
            case .signal: .signalData
            case .encrypted: .encryptedData
            }
        case let .live(_, security):
            switch security {
            case .plain: .plainLive
            case .signal: .signalLive
            case .encrypted: .encryptedLive
            }
        case let .transcript(_, security):
            switch security {
            case .plain: .plainTranscript
            case .signal: .signalTranscript
            case .encrypted: .encryptedTranscript
            }
        }
    }
    
}

public struct OutgoingMessageRequest: Sendable, Equatable {
    
    public let messageID: String
    public let conversationID: String
    public let recipientID: String?
    public let payload: OutgoingMessagePayload
    public let quoteMessageID: String?
    public let expireIn: Int64
    public var silentNotification = false
    public var createdAt: String?
    
    public init(
        messageID: String,
        conversationID: String,
        recipientID: String?,
        payload: OutgoingMessagePayload,
        quoteMessageID: String?,
        expireIn: Int64,
    ) {
        self.messageID = messageID
        self.conversationID = conversationID
        self.recipientID = recipientID
        self.payload = payload
        self.quoteMessageID = quoteMessageID
        self.expireIn = expireIn
    }
    
}
