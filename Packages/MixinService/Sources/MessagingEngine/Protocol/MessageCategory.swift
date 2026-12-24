import Foundation

public enum MessageCategory: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    
    case signalKey = "SIGNAL_KEY"
    case signalText = "SIGNAL_TEXT"
    case signalImage = "SIGNAL_IMAGE"
    case signalVideo = "SIGNAL_VIDEO"
    case signalData = "SIGNAL_DATA"
    case signalSticker = "SIGNAL_STICKER"
    case signalContact = "SIGNAL_CONTACT"
    case signalAudio = "SIGNAL_AUDIO"
    case signalLive = "SIGNAL_LIVE"
    case signalPost = "SIGNAL_POST"
    case signalLocation = "SIGNAL_LOCATION"
    case signalTranscript = "SIGNAL_TRANSCRIPT"
    
    case plainText = "PLAIN_TEXT"
    case plainImage = "PLAIN_IMAGE"
    case plainVideo = "PLAIN_VIDEO"
    case plainData = "PLAIN_DATA"
    case plainSticker = "PLAIN_STICKER"
    case plainContact = "PLAIN_CONTACT"
    case plainJSON = "PLAIN_JSON"
    case plainAudio = "PLAIN_AUDIO"
    case plainLive = "PLAIN_LIVE"
    case plainPost = "PLAIN_POST"
    case plainLocation = "PLAIN_LOCATION"
    case plainTranscript = "PLAIN_TRANSCRIPT"
    
    case encryptedText = "ENCRYPTED_TEXT"
    case encryptedImage = "ENCRYPTED_IMAGE"
    case encryptedVideo = "ENCRYPTED_VIDEO"
    case encryptedSticker = "ENCRYPTED_STICKER"
    case encryptedData = "ENCRYPTED_DATA"
    case encryptedContact = "ENCRYPTED_CONTACT"
    case encryptedAudio = "ENCRYPTED_AUDIO"
    case encryptedLive = "ENCRYPTED_LIVE"
    case encryptedPost = "ENCRYPTED_POST"
    case encryptedLocation = "ENCRYPTED_LOCATION"
    case encryptedTranscript = "ENCRYPTED_TRANSCRIPT"
    
    case appCard = "APP_CARD"
    case appButtonGroup = "APP_BUTTON_GROUP"
    
    case systemConversation = "SYSTEM_CONVERSATION"
    case systemAccountSnapshot = "SYSTEM_ACCOUNT_SNAPSHOT"
    case systemSafeSnapshot = "SYSTEM_SAFE_SNAPSHOT"
    case systemSafeInscription = "SYSTEM_SAFE_INSCRIPTION"
    case systemSession = "SYSTEM_SESSION"
    case systemUser = "SYSTEM_USER"
    case systemCircle = "SYSTEM_CIRCLE"
    
    case messageRecall = "MESSAGE_RECALL"
    case messagePin = "MESSAGE_PIN"
    
    case webRTCAudioOffer = "WEBRTC_AUDIO_OFFER"
    case webRTCAudioAnswer = "WEBRTC_AUDIO_ANSWER"
    case webRTCAudioCancel = "WEBRTC_AUDIO_CANCEL"
    case webRTCAudioDecline = "WEBRTC_AUDIO_DECLINE"
    case webRTCAudioBusy = "WEBRTC_AUDIO_BUSY"
    case webRTCAudioFailed = "WEBRTC_AUDIO_FAILED"
    case webRTCAudioEnd = "WEBRTC_AUDIO_END"
    case webRTCICECandidate = "WEBRTC_ICE_CANDIDATE"
    
    case krakenInvite = "KRAKEN_INVITE"
    case krakenPublish = "KRAKEN_PUBLISH"
    case krakenSubscribe = "KRAKEN_SUBSCRIBE"
    case krakenAnswer = "KRAKEN_ANSWER"
    case krakenTrickle = "KRAKEN_TRICKLE"
    case krakenEnd = "KRAKEN_END"
    case krakenCancel = "KRAKEN_CANCEL"
    case krakenDecline = "KRAKEN_DECLINE"
    case krakenRestart = "KRAKEN_RESTART"
    
    case extUnread = "EXT_UNREAD"
    case extEncryption = "EXT_ENCRYPTION"
    case unknown = "UNKNOWN"
    
    public var isSignal: Bool {
        rawValue.hasPrefix("SIGNAL_")
    }
    
    public var isPlain: Bool {
        rawValue.hasPrefix("PLAIN_")
    }
    
    public var isEncrypted: Bool {
        rawValue.hasPrefix("ENCRYPTED_")
    }
    
    public var isSystem: Bool {
        rawValue.hasPrefix("SYSTEM_")
    }
    
    public var isWebRTC: Bool {
        rawValue.hasPrefix("WEBRTC_")
    }
    
    public var isKraken: Bool {
        rawValue.hasPrefix("KRAKEN_")
    }
    
    public var isCall: Bool {
        isWebRTC || isKraken
    }
    
    public var plainFallback: MessageCategory? {
        guard isEncrypted else {
            return nil
        }
        return MessageCategory(rawValue: "PLAIN_" + rawValue.dropFirst("ENCRYPTED_".count))
    }
    
    var usesBase64ContentPayload: Bool {
        switch self {
        case .signalSticker, .plainSticker, .encryptedSticker,
             .signalContact, .plainContact, .encryptedContact,
             .signalImage, .plainImage, .encryptedImage,
             .signalVideo, .plainVideo, .encryptedVideo,
             .signalData, .plainData, .encryptedData,
             .signalAudio, .plainAudio, .encryptedAudio,
             .signalLive, .plainLive, .encryptedLive,
             .appCard:
            true
        default:
            false
        }
    }
    
    public var isMedia: Bool {
        switch self {
        case .signalImage, .plainImage, .encryptedImage,
             .signalVideo, .plainVideo, .encryptedVideo,
             .signalAudio, .plainAudio, .encryptedAudio,
             .signalData, .plainData, .encryptedData:
            true
        default:
            false
        }
    }
    
    public static let allMediaCategories: [MessageCategory] = [
        .signalImage, .plainImage, .encryptedImage,
        .signalVideo, .plainVideo, .encryptedVideo,
        .signalAudio, .plainAudio, .encryptedAudio,
        .signalData, .plainData, .encryptedData,
    ]
    
    public static let allMediaCategoryRawValues: [String] = allMediaCategories.map(\.rawValue)
    
    public static func isMediaCategory(_ rawCategory: String) -> Bool {
        guard let category = MessageCategory(rawValue: rawCategory) else {
            return false
        }
        return category.isMedia
    }
    
    static let supportedSignalContentCategories: [MessageCategory] = [
        .signalText,
        .signalPost,
        .signalSticker,
        .signalContact,
        .signalLocation,
        .signalImage,
        .signalVideo,
        .signalAudio,
        .signalData,
        .signalLive,
        .signalTranscript,
    ]
    
    static let supportedPlainContentCategories: [MessageCategory] = [
        .plainText,
        .plainPost,
        .plainSticker,
        .plainContact,
        .plainLocation,
        .plainImage,
        .plainVideo,
        .plainAudio,
        .plainData,
        .plainLive,
        .plainTranscript,
    ]
    
    static let supportedEncryptedContentCategories: [MessageCategory] = [
        .encryptedText,
        .encryptedPost,
        .encryptedSticker,
        .encryptedContact,
        .encryptedLocation,
        .encryptedImage,
        .encryptedVideo,
        .encryptedAudio,
        .encryptedData,
        .encryptedLive,
        .encryptedTranscript,
    ]
    
    static let supportedOutgoingCategoryRawValues: [String] = (
        supportedSignalContentCategories
        + supportedPlainContentCategories
        + supportedEncryptedContentCategories
        + [.appCard]
    ).map(\.rawValue)
    
    public var isLegalIncoming: Bool {
        switch self {
        case .unknown, .extUnread, .extEncryption:
            false
        default:
            true
        }
    }
    
    public var defaultIncomingAckStatus: MessageStatus {
        switch self {
        case .signalKey,
             .plainJSON,
             .messageRecall,
             .systemConversation,
             .systemAccountSnapshot,
             .systemSafeSnapshot,
             .systemSafeInscription,
             .systemSession,
             .systemUser,
             .systemCircle:
            .read
        default:
            .delivered
        }
    }
    
    public static func isLegalIncoming(_ rawCategory: String) -> Bool {
        guard let category = MessageCategory(rawValue: rawCategory) else {
            return false
        }
        return category.isLegalIncoming
    }
    
    public static func defaultIncomingAckStatus(for rawCategory: String) -> MessageStatus {
        if let category = MessageCategory(rawValue: rawCategory) {
            return category.defaultIncomingAckStatus
        }
        if rawCategory.hasPrefix("SYSTEM_") {
            return .read
        }
        return .delivered
    }
    
}
