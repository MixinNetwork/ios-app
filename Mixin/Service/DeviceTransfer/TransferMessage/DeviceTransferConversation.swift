import Foundation
import MixinClient

struct DeviceTransferConversation {
    
    let conversationId: String
    let ownerId: String?
    let category: String?
    let name: String?
    let iconURL: String?
    let announcement: String?
    let lastMessageId: String?
    let lastMessageCreatedAt: String?
    let lastReadMessageId: String?
    let unseenMessageCount: Int?
    let status: Int
    let draft: String?
    let muteUntil: String?
    let codeUrl: String?
    let pinTime: String?
    let expireIn: Int64?
    let createdAt: String
    
    init(conversation: Conversation, to platform: DeviceTransferPlatform) {
        conversationId = conversation.conversationID
        ownerId = conversation.ownerID
        category = conversation.category
        name = conversation.name
        iconURL = Self.remoteIconURL(from: conversation.iconURL)
        announcement = conversation.announcement
        lastMessageId = conversation.lastMessageID
        lastMessageCreatedAt = conversation.lastMessageCreatedAt
        lastReadMessageId = conversation.lastReadMessageID
        unseenMessageCount = conversation.unseenMessageCount
        switch platform {
        case .iOS:
            status = conversation.status
        case .other:
            status = ConversationStatusConverter.toOtherPlatform(status: conversation.status).rawValue
        }
        draft = conversation.draft
        muteUntil = conversation.muteUntil
        codeUrl = conversation.codeURL
        pinTime = conversation.pinTime
        expireIn = conversation.expireIn
        createdAt = conversation.createdAt.isEmpty ? "2017-10-25T00:00:00.000Z" : conversation.createdAt
    }
    
    func toConversation(from platform: DeviceTransferPlatform) -> Conversation {
        let conversationStatus: Int
        switch platform {
        case .iOS:
            conversationStatus = status
        case .other:
            conversationStatus = ConversationStatusConverter.toiOSPlatform(status: status).rawValue
        }
        return Conversation(
            conversationID: conversationId,
            ownerID: ownerId,
            category: category,
            name: name,
            iconURL: Self.remoteIconURL(from: iconURL),
            announcement: announcement,
            lastMessageID: lastMessageId,
            lastMessageCreatedAt: lastMessageCreatedAt,
            lastReadMessageID: lastReadMessageId,
            unseenMessageCount: 0,
            status: conversationStatus,
            draft: draft,
            muteUntil: muteUntil,
            codeURL: codeUrl,
            pinTime: pinTime,
            expireIn: expireIn,
            createdAt: createdAt,
        )
    }
    
    private static func remoteIconURL(from iconURL: String?) -> String? {
        if let iconURL, !iconURL.isEmpty, URL(string: iconURL)?.scheme != nil {
            iconURL
        } else {
            nil
        }
    }
    
    private enum ConversationStatusConverter {
        
        enum OtherPlatformConversationStatus: Int {
            case START = 0
            case FAILURE = 1
            case SUCCESS = 2
            case QUIT = 3
        }
        
        static func toiOSPlatform(status: Int) -> ConversationStatus {
            if let status = OtherPlatformConversationStatus(rawValue: status) {
                switch status {
                case .START, .FAILURE:
                    return .start
                case .SUCCESS:
                    return .success
                case .QUIT:
                    return .quit
                }
            } else {
                return .start
            }
        }
        
        static func toOtherPlatform(status: Int) -> OtherPlatformConversationStatus {
            if let status = ConversationStatus(rawValue: status) {
                switch status {
                case .start:
                    return .START
                case .success:
                    return .SUCCESS
                case .quit:
                    return .QUIT
                }
            } else {
                return .START
            }
        }
        
    }
    
}

extension DeviceTransferConversation: DeviceTransferRecord {
    
    enum CodingKeys: String, CodingKey {
        case conversationId = "conversation_id"
        case ownerId = "owner_id"
        case category
        case name
        case iconURL = "icon_url"
        case announcement
        case lastMessageId = "last_message_id"
        case lastMessageCreatedAt = "last_message_created_at"
        case lastReadMessageId = "last_read_message_id"
        case unseenMessageCount = "unseen_message_count"
        case status
        case draft
        case muteUntil = "mute_until"
        case codeUrl = "code_url"
        case pinTime = "pin_time"
        case expireIn = "expire_in"
        case createdAt = "created_at"
    }
    
}
