import UIKit
import MixinFoundation
import MessagingEngine
import MixinClient

class MessageReceiver {
    
    enum Item {
        case group(ConversationItem)
        case user(UserItem)
    }
    
    let conversationId: String
    let name: String
    let badgeImage: UIImage?
    let item: Item
    
    init?(conversation: ConversationItem, owner: UserItem?) {
        if conversation.category == ConversationCategory.contact.rawValue {
            let userId = conversation.ownerId
            guard let user = owner, user.userId == userId else {
                return nil
            }
            name = user.fullName
            badgeImage = user.badge?.smallImage
            item = .user(user)
        } else if conversation.category == ConversationCategory.group.rawValue {
            name = conversation.name
            badgeImage = R.image.group_indicator_small()
            item = .group(conversation)
        } else {
            return nil
        }
        conversationId = conversation.conversationId
    }
    
    init(user: UserItem, userID: String) {
        name = user.fullName
        badgeImage = user.badge?.smallImage
        item = .user(user)
        conversationId = UUID.uniqueObjectIDString(min(userID, user.userId) + max(userID, user.userId))
    }
    
    func matches(lowercasedKeyword keyword: String) -> Bool {
        switch item {
        case let .group(conversation):
            return conversation.name.lowercased().contains(keyword)
        case let .user(user):
            return user.matches(lowercasedKeyword: keyword)
        }
    }
    
}

extension MessageReceiver: Equatable {
    
    static func == (lhs: MessageReceiver, rhs: MessageReceiver) -> Bool {
        return lhs.conversationId == rhs.conversationId
    }
    
}

extension MessageReceiver: Hashable {
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(conversationId)
    }
    
}
