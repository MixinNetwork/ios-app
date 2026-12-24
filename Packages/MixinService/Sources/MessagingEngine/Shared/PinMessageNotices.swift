import Foundation
import MixinFoundation
import MixinStorage

struct PinMessageNotices {
    
    private(set) var messages: [Message] = []
    private(set) var mentions: [UserStore.IncomingMessageMention] = []
    private(set) var pinnedIDs: [String] = []
    private(set) var bannerMessageID: String?
    
    init(
        messageIDs: [String],
        firstNoticeID: String,
        conversationID: String,
        userID: String,
        createdAt: String,
        includeMissing: Bool,
        userStore: UserStore,
    ) async throws {
        var seen: Set<String> = []
        let ids = messageIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
        let fetched = try await userStore.messages.fetch(ids: ids)
        let references = Dictionary(uniqueKeysWithValues: fetched.map { ($0.messageID, $0) })
        for referencedID in ids {
            let reference = references[referencedID]
            guard reference.map({ $0.conversationID == conversationID }) ?? includeMissing else {
                continue
            }
            let noticeMessageID = messages.isEmpty ? firstNoticeID : UUID().uuidString.lowercased()
            let content: String?
            if let reference {
                let localContent = PinMessageLocalContent(category: reference.category, content: reference.content)
                content = String(decoding: try JSONEncoder.default.encode(localContent), as: UTF8.self)
                if let json = try await MessageMentionSupport.resolvePinNoticeMentions(
                    content: reference.content,
                    category: reference.category,
                    userStore: userStore,
                ) {
                    mentions.append(.init(
                        messageID: noticeMessageID,
                        conversationID: conversationID,
                        mentionsJSON: json,
                        hasRead: true,
                    ))
                }
                pinnedIDs.append(referencedID)
                bannerMessageID = noticeMessageID
            } else {
                content = nil
            }
            let notice = Message(
                messageID: noticeMessageID,
                conversationID: conversationID,
                userID: userID,
                category: MessageCategory.messagePin.rawValue,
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
                status: MessageStatus.delivered.rawValue,
                action: TransferPinAction.pin.rawValue,
                participantID: nil,
                snapshotID: nil,
                name: nil,
                stickerID: nil,
                sharedUserID: nil,
                quoteMessageID: referencedID,
                quoteContent: nil,
                createdAt: createdAt,
                albumID: nil,
                caption: nil,
            )
            messages.append(notice)
        }
    }
    
}
