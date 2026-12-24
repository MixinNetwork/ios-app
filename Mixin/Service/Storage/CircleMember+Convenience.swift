import Foundation
import MixinClient

extension CircleMember {
    
    convenience init(user: UserItem, accountID: String) {
        let conversationId = UUID.uniqueObjectIDString(min(accountID, user.userId) + max(accountID, user.userId))
        self.init(conversationId: conversationId,
                  userId: user.userId,
                  category: ConversationCategory.contact.rawValue,
                  name: user.fullName,
                  iconUrl: user.avatarUrl,
                  identityNumber: user.identityNumber,
                  phoneNumber: user.phone,
                  isVerified: user.isVerified,
                  membership: user.membership)
    }
    
    convenience init(conversation: ConversationItem) {
        let isGroup = conversation.category == ConversationCategory.group.rawValue
        self.init(conversationId: conversation.conversationId,
                  userId: conversation.ownerId,
                  category: conversation.category ?? ConversationCategory.contact.rawValue,
                  name: conversation.getConversationName(),
                  iconUrl: isGroup ? conversation.iconUrl : conversation.ownerAvatarUrl,
                  identityNumber: conversation.ownerIdentityNumber,
                  phoneNumber: nil,
                  isVerified: conversation.ownerIsVerified,
                  membership: conversation.ownerMembership)
    }
    
}
