import Foundation
import MixinFoundation
import MixinStorage

extension OutgoingMessageRequest {
    
    public enum Recipient: Sendable {
        case group
        case contact(id: String)
        case bot(id: String, capabilities: [String])
    }
    
    public init(
        message: Message,
        children: [TranscriptMessage]?,
        recipient: Recipient,
        attachments: AttachmentStorageLocation,
        silent: Bool,
        expireIn: Int64,
    ) throws {
        let recipientID: String?
        let security: OutgoingTransportSecurity
        switch recipient {
        case .group:
            recipientID = nil
            security = .signal
        case let .contact(id):
            recipientID = id
            security = .signal
        case let .bot(id, capabilities):
            recipientID = id
            security = capabilities.contains("ENCRYPTED") ? .encrypted : .plain
        }
        
        let payload: OutgoingMessagePayload
        let content = message.content ?? ""
        let category = message.category
        if category.hasSuffix("_TEXT") {
            payload = .text(content, security: security)
        } else if category.hasSuffix("_POST") {
            payload = .post(content, security: security)
        } else if category.hasSuffix("_STICKER"), let id = message.stickerID {
            payload = .sticker(stickerID: id, assetURL: message.mediaURL, security: security)
        } else if category.hasSuffix("_CONTACT"), let id = message.sharedUserID {
            payload = .contact(userID: id, security: security)
        } else if category.hasSuffix("_LOCATION") {
            let location = try JSONDecoder.default.decode(LocationPayload.self, from: Data(content.utf8))
            payload = .location(location, security: security)
        } else if category.hasSuffix("_LIVE") {
            let live = try JSONDecoder.default.decode(TransferLiveData.self, from: Data(content.utf8))
            payload = .live(live, security: security)
        } else if category == "APP_CARD" {
            let data = Data(base64Encoded: content) ?? Data(content.utf8)
            payload = .appCard(try JSONDecoder.default.decode(AppCardPayload.self, from: data))
        } else if category.hasSuffix("_TRANSCRIPT"), let children {
            payload = .transcript(children, security: security)
        } else if let filename = message.mediaURL {
            let size: Int64
            if category.hasSuffix("_IMAGE"), filename.hasPrefix("http") {
                size = message.mediaSize ?? 0
            } else if let directory = AttachmentStorageDirectory(messageCategory: category),
                      let url = attachments.fileURL(for: directory, filename: filename) {
                if let mediaSize = message.mediaSize {
                    size = mediaSize
                } else {
                    let values = try url.resourceValues(forKeys: [.fileSizeKey])
                    size = Int64(values.fileSize ?? 0)
                }
            } else {
                throw MessagingEngineError.invalidMessage(category)
            }
            let draft = OutgoingAttachmentDraft(
                mediaURL: filename,
                mimeType: message.mediaMimeType ?? "application/octet-stream",
                size: size,
                width: message.mediaWidth,
                height: message.mediaHeight,
                duration: message.mediaDuration,
                waveform: message.mediaWaveform,
                thumbnail: message.thumbImage,
                name: message.name,
                caption: message.caption,
                existingAttachment: AttachmentExtra.decode(from: content),
                existingMediaKey: message.mediaKey,
                existingMediaDigest: message.mediaDigest,
            )
            if category.hasSuffix("_IMAGE") {
                payload = .image(draft, security: security)
            } else if category.hasSuffix("_VIDEO") {
                payload = .video(draft, security: security)
            } else if category.hasSuffix("_AUDIO") {
                payload = .audio(draft, security: security)
            } else if category.hasSuffix("_DATA") {
                payload = .data(draft, security: security)
            } else {
                throw MessagingEngineError.invalidMessage(category)
            }
        } else {
            throw MessagingEngineError.invalidMessage(category)
        }
        self.init(
            messageID: message.messageID,
            conversationID: message.conversationID,
            recipientID: recipientID,
            payload: payload,
            quoteMessageID: message.quoteMessageID,
            expireIn: expireIn,
        )
        self.createdAt = message.createdAt
        self.silentNotification = silent
    }
    
}
