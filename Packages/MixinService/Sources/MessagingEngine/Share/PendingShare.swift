import Foundation

/// A share prepared by the Share Extension. Transport security and expiration depend on the
/// conversation, they are resolved when the share is enqueued.
struct PendingShare: Codable, Sendable {
    
    enum Content: Codable, Sendable {
        
        case text(String)
        case post(String)
        case image(OutgoingAttachmentDraft)
        case video(OutgoingAttachmentDraft)
        case audio(OutgoingAttachmentDraft)
        case data(OutgoingAttachmentDraft)
        
        init(payload: OutgoingMessagePayload) throws(MessagingEngineError) {
            self = switch payload {
            case let .text(text, _):
                .text(text)
            case let .post(post, _):
                .post(post)
            case let .image(draft, _):
                .image(draft)
            case let .video(draft, _):
                .video(draft)
            case let .audio(draft, _):
                .audio(draft)
            case let .data(draft, _):
                .data(draft)
            case .sticker, .contact, .location, .appCard, .live, .transcript:
                throw .invalidMessage("Unsupported shared content")
            }
        }
        
        func payload(security: OutgoingTransportSecurity) -> OutgoingMessagePayload {
            switch self {
            case let .text(text):
                .text(text, security: security)
            case let .post(post):
                .post(post, security: security)
            case let .image(draft):
                .image(draft, security: security)
            case let .video(draft):
                .video(draft, security: security)
            case let .audio(draft):
                .audio(draft, security: security)
            case let .data(draft):
                .data(draft, security: security)
            }
        }
        
    }
    
    struct Item: Codable, Sendable {
        let messageID: String
        let content: Content
    }
    
    let conversationID: String
    let recipientID: String?
    let items: [Item]
    
}
