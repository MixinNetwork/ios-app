import MessagingEngine
import MixinClient

extension SystemConversationAction {
    
    enum ExpirationMessageStyle {
        case summary
        case readOnly
        case editable
    }
    
    static func getSystemMessage(
        currentUserID: String?,
        actionName: String?,
        userId: String,
        userFullName: String,
        participantId: String?,
        participantFullName: String?,
        content: String?,
        style: ExpirationMessageStyle,
    ) -> String {
        let action = actionName ?? ""
        let isParticipantMyself = participantId == currentUserID
        let operatorName = userId == currentUserID ? R.string.localizable.you() : userFullName
        let participantName = isParticipantMyself ? R.string.localizable.you() : participantFullName ?? ""
        let operateeName = isParticipantMyself ? R.string.localizable.you().lowercased() : participantFullName ?? ""
        switch action {
        case SystemConversationAction.create.rawValue:
            return R.string.localizable.created_this_group(operatorName)
        case SystemConversationAction.add.rawValue:
            return R.string.localizable.chat_group_add(operatorName, operateeName)
        case SystemConversationAction.remove.rawValue:
            return R.string.localizable.chat_group_remove(operatorName, operateeName)
        case SystemConversationAction.join.rawValue:
            return R.string.localizable.chat_group_join(participantName)
        case SystemConversationAction.exit.rawValue:
            return R.string.localizable.chat_group_exit(participantName)
        case SystemConversationAction.role.rawValue:
            return R.string.localizable.now_an_addmin(participantName)
        case SystemConversationAction.expire.rawValue:
            if let expireIn = content?.int64Value {
                if expireIn > 0 {
                    let title = ExpiredMessageDurationFormatter.string(from: expireIn)
                    switch style {
                    case .summary:
                        return R.string.localizable.set_disappearing_message_time_to(operatorName, title)
                    case .readOnly:
                        return R.string.localizable.set_disappearing_message_time_to_read_only(operatorName, title)
                    case .editable:
                        return R.string.localizable.set_disappearing_message_time_to_editable(operatorName, title)
                    }
                } else {
                    switch style {
                    case .summary:
                        return R.string.localizable.disable_disappearing_message(operatorName)
                    case .readOnly:
                        return R.string.localizable.disable_disappearing_message_read_only(operatorName)
                    case .editable:
                        return R.string.localizable.disable_disappearing_message_editable(operatorName)
                    }
                }
            } else {
                switch style {
                case .summary:
                    return R.string.localizable.changed_disappearing_message_settings(operatorName)
                case .readOnly:
                    return R.string.localizable.changed_disappearing_message_settings_read_only(operatorName)
                case .editable:
                    return R.string.localizable.changed_disappearing_message_settings_editable(operatorName)
                }
            }
        default:
            if let content = content, !content.isEmpty {
                return content
            } else {
                return R.string.localizable.message_not_support()
            }
        }
    }
}
