import Foundation

/// Structured representation of `UNNotificationContent.userInfo`.
///
/// Content from the server carries only `conversationID` and `remoteMessageID`, others are
/// available after the notification is processed by the app or the notification service extension.
public struct NotificationContentUserInfo: Equatable, Sendable {
    
    public struct Owner: Equatable, Sendable {
        
        public let userID: String
        public let fullName: String
        public let identityNumber: String
        public let avatarURL: String
        public let appID: String?
        
        public init(
            userID: String,
            fullName: String,
            identityNumber: String,
            avatarURL: String,
            appID: String?,
        ) {
            self.userID = userID
            self.fullName = fullName
            self.identityNumber = identityNumber
            self.avatarURL = avatarURL
            self.appID = appID
        }
        
    }
    
    public let conversationID: String?
    public let conversationCategory: String?
    
    /// ID of the message in pushes from the server
    public let remoteMessageID: String?
    
    /// ID of the message in locally composed content
    public let messageID: String?
    
    public let owner: Owner?
    
    public init(
        conversationID: String?,
        conversationCategory: String? = nil,
        remoteMessageID: String? = nil,
        messageID: String? = nil,
        owner: Owner? = nil,
    ) {
        self.conversationID = conversationID
        self.conversationCategory = conversationCategory
        self.remoteMessageID = remoteMessageID
        self.messageID = messageID
        self.owner = owner
    }
    
}

// MARK: - Dictionary Conversion
extension NotificationContentUserInfo {
    
    private enum Key {
        static let conversationID = "conversation_id"
        static let conversationCategory = "mixin_conv_catg"
        static let remoteMessageID = "message_id"
        static let messageID = "mixin_msg_id"
        static let ownerUserID = "mixin_usr_id"
        static let ownerFullName = "mixin_usr_name"
        static let ownerIdentityNumber = "mixin_usr_idnum"
        static let ownerAvatarURL = "mixin_usr_avtr"
        static let ownerAppID = "mixin_usr_app_id"
    }
    
    public var dictionary: [AnyHashable: Any] {
        var dictionary: [AnyHashable: Any] = [:]
        dictionary[Key.conversationID] = conversationID
        dictionary[Key.conversationCategory] = conversationCategory
        dictionary[Key.remoteMessageID] = remoteMessageID
        dictionary[Key.messageID] = messageID
        if let owner {
            dictionary[Key.ownerUserID] = owner.userID
            dictionary[Key.ownerFullName] = owner.fullName
            dictionary[Key.ownerIdentityNumber] = owner.identityNumber
            dictionary[Key.ownerAvatarURL] = owner.avatarURL
            dictionary[Key.ownerAppID] = owner.appID
        }
        return dictionary
    }
    
    public init(dictionary: [AnyHashable: Any]) {
        let owner: Owner?
        if let userID = dictionary[Key.ownerUserID] as? String,
           let fullName = dictionary[Key.ownerFullName] as? String,
           let identityNumber = dictionary[Key.ownerIdentityNumber] as? String,
           let avatarURL = dictionary[Key.ownerAvatarURL] as? String
        {
            owner = Owner(
                userID: userID,
                fullName: fullName,
                identityNumber: identityNumber,
                avatarURL: avatarURL,
                appID: dictionary[Key.ownerAppID] as? String,
            )
        } else {
            owner = nil
        }
        self.init(
            conversationID: dictionary[Key.conversationID] as? String,
            conversationCategory: dictionary[Key.conversationCategory] as? String,
            remoteMessageID: dictionary[Key.remoteMessageID] as? String,
            messageID: dictionary[Key.messageID] as? String,
            owner: owner,
        )
    }
    
}
