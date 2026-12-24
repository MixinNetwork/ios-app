import MixinClient
import UserNotifications

extension UNMutableNotificationContent {
    
    convenience init?(payload: NotificationPayload, raw: UNNotificationContent) {
        self.init()
        badge = NSNumber(value: payload.unreadCount)
        let message = payload.message
        guard message.status != MessageStatus.failed.rawValue,
              let conversation = payload.conversation,
              let category = conversation.category
        else {
            return nil
        }
        
        let senderName = payload.sender?.fullName ?? ""
        let isGroup = category == ConversationCategory.group.rawValue
        if isGroup {
            title = conversation.name ?? raw.title
        } else {
            title = payload.representativeOwner?.fullName ?? payload.sender?.fullName ?? raw.title
        }
        
        if payload.showPreview {
            var content = message.content ?? ""
            if message.category.hasSuffix("_TEXT") {
                for number in payload.mentions.keys.sorted(by: { $0.count > $1.count }) {
                    if let name = payload.mentions[number] {
                        content = content.replacingOccurrences(of: "@\(number)", with: "@\(name)")
                    }
                }
            } else if message.category.hasSuffix("_POST") {
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                let line = trimmed.prefix { !$0.isNewline }
                let fragment = String(line.prefix(60))
                let markdown = try? AttributedString(markdown: fragment)
                content = (markdown.map { String($0.characters) } ?? fragment) + (line.count > 60 ? "..." : "")
            }
            body = NotificationPreview.text(
                category: message.category,
                content: content,
                userFullName: senderName,
                includeSender: isGroup || payload.representativeOwner != nil,
                snapshotType: message.action,
            )
        } else {
            body = R.string.localizable.you_have_a_new_message()
        }
        
        let owner: NotificationContentUserInfo.Owner?
        if category == ConversationCategory.contact.rawValue, let sender = payload.sender {
            owner = NotificationContentUserInfo.Owner(
                userID: sender.userID,
                fullName: senderName,
                identityNumber: sender.identityNumber,
                avatarURL: sender.avatarURL ?? "",
                appID: sender.appID,
            )
        } else {
            owner = nil
        }
        userInfo = NotificationContentUserInfo(
            conversationID: conversation.conversationID,
            conversationCategory: category,
            messageID: message.messageID,
            owner: owner,
        ).dictionary
        
        sound = raw.sound == nil ? nil : UNNotificationSound(named: UNNotificationSoundName("mixin.caf"))
        categoryIdentifier = "message"
        threadIdentifier = conversation.conversationID
    }
    
}
