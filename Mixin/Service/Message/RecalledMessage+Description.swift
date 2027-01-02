import MixinClient

enum RecalledMessage {
    
    static func description(item: MessageItem, currentUserID: String?) -> String {
        if let participantUserId = item.participantUserId {
            description(
                actorID: participantUserId,
                actorName: item.participantFullName,
                currentUserID: currentUserID,
            )
        } else {
            description(
                actorID: item.userId,
                actorName: item.userFullName,
                currentUserID: currentUserID,
            )
        }
    }
    
    static func description(item: ConversationItem, currentUserID: String?) -> String {
        if let participantUserId = item.participantUserId {
            description(
                actorID: participantUserId,
                actorName: item.participantFullName,
                currentUserID: currentUserID,
            )
        } else {
            description(
                actorID: item.senderId,
                actorName: item.senderFullName,
                currentUserID: currentUserID,
            )
        }
    }
    
    private static func description(
        actorID: String,
        actorName: String?,
        currentUserID: String?,
    ) -> String {
        if let currentUserID, actorID == currentUserID {
            return R.string.localizable.you_deleted_this_message()
        } else if let actorName, !actorName.isEmpty {
            return R.string.localizable.deleted_this_message(actorName)
        } else {
            return R.string.localizable.this_message_was_deleted()
        }
    }
    
}
