import UserNotifications

public extension UNNotificationContent {
    
    enum UserInfoKey {
        public static let conversationID = "conversation_id"
        public static let conversationCategory = "mixin_conv_catg"
        public static let remoteMessageID = "message_id"
        public static let messageID = "mixin_msg_id"
        public static let ownerUserID = "mixin_usr_id"
        public static let ownerUserFullName = "mixin_usr_name"
        public static let ownerUserIdentityNumber = "mixin_usr_idnum"
        public static let ownerUserAvatarURL = "mixin_usr_avtr"
        public static let ownerUserAppID = "mixin_usr_app_id"
    }
    
}
