import Foundation
import UserNotifications
import MixinClient

public extension UNMutableNotificationContent {
    
    convenience init(
        message: MessageItem,
        ownerUser: UserItem?,
        conversation: ConversationItem,
        currentUserID: String,
        showMessagePreview: Bool,
        silent: Bool,
    ) {
        self.init()
        
        let conversationIsGroup = conversation.isGroup()
        let isRepresentativeMessage: Bool
        if message.userId == currentUserID {
            isRepresentativeMessage = false
        } else if conversation.category == ConversationCategory.group.rawValue {
            isRepresentativeMessage = true
        } else {
            isRepresentativeMessage = conversation.ownerId != message.userId && conversation.category == ConversationCategory.contact.rawValue
        }
        
        if conversationIsGroup {
            title = conversation.name
        } else if isRepresentativeMessage {
            title = conversation.ownerFullName
        } else {
            title = message.userFullName ?? ""
        }
        
        if showMessagePreview {
            let content = message.category.hasSuffix("_POST")
                ? message.markdownControlCodeRemovedContent
                : message.mentionedFullnameReplacedContent
            body = NotificationPreview.text(
                category: message.category,
                content: content,
                userFullName: message.userFullName ?? "",
                includeSender: conversationIsGroup || isRepresentativeMessage,
                snapshotType: message.snapshotType,
            )
        } else {
            body = R.string.localizable.you_have_a_new_message()
        }
        
        userInfo = NotificationContentUserInfo(
            conversationID: conversation.conversationId,
            conversationCategory: conversation.category,
            messageID: message.messageId,
            owner: ownerUser.map { user in
                NotificationContentUserInfo.Owner(
                    userID: user.userId,
                    fullName: user.fullName,
                    identityNumber: user.identityNumber,
                    avatarURL: user.avatarUrl,
                    appID: user.appId,
                )
            },
        ).dictionary
        
        sound = silent ? nil : .mixin
        categoryIdentifier = NotificationCategoryIdentifier.message
        threadIdentifier = conversation.conversationId
    }
    
}

extension UserItem {
    
    static func createUser(from owner: NotificationContentUserInfo.Owner) -> UserItem {
        createUser(
            userId: owner.userID,
            fullName: owner.fullName,
            identityNumber: owner.identityNumber,
            avatarUrl: owner.avatarURL,
            appId: owner.appID,
            membership: nil,
        )
    }
    
}
