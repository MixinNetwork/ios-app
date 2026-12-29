import Foundation
import UserNotifications
import UIKit
import MixinClient

@MainActor
final class NotificationManager: NSObject {
    
    struct Reply: Sendable {
        
        enum Recipient: Sendable {
            case group
            case contact(id: String)
            case bot(id: String)
        }
        
        let messageID: String
        let conversationID: String
        let recipient: Recipient
        let text: String
        let quoteMessageID: String
        
    }
    
    enum ReplyFailure {
        
        /// The app may be suspended or killed before the result is known.
        case unconfirmed
        
        /// The reply is persisted, and will be sent on next launch.
        case notSent
        
        /// The reply is dropped or rejected.
        case failed
        
    }
    
    static let shared = NotificationManager()
    
    private var notificationWasAuthorized: Bool?
    
    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive(_:)),
            name: UIApplication.didBecomeActiveNotification,
            object: nil,
        )
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    func registerForRemoteNotificationsIfAuthorized() {
        getAuthorized { isAuthorized in
            self.notificationWasAuthorized = isAuthorized
            if isAuthorized {
                PushNotificationDiagnostic.global.token = .requested(Date())
                UIApplication.shared.registerForRemoteNotifications()
            } else {
                PushNotificationDiagnostic.global.token = .unauthorized
            }
        }
    }
    
    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound, .badge]
        ) { granted, error in
            DispatchQueue.main.async {
                NotificationManager.shared.registerForRemoteNotificationsIfAuthorized()
            }
            EventReporting.updateNotificationAuthorization()
        }
    }
    
    func requestCallNotification(id: String, name: String) {
        let content = UNMutableNotificationContent()
        content.title = name
        content.body = R.string.localizable.alert_key_contact_audio_call_message()
        content.sound = .call
        content.categoryIdentifier = NotificationCategoryIdentifier.call
        let request = UNNotificationRequest(
            identifier: id,
            content: content,
            trigger: nil,
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
    
    func requestDeclinedCallNotification(username: String?, messageId: String) {
        let content = UNMutableNotificationContent()
        content.title = username ?? ""
        content.body = R.string.localizable.voice_call_has_been_declined()
        content.sound = .mixin
        content.categoryIdentifier = NotificationCategoryIdentifier.call
        let request = UNNotificationRequest(
            identifier: messageId,
            content: content,
            trigger: nil,
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
    
    func requestDeclinedGroupCallNotification(localizedName: String, messageId: String) {
        let content = UNMutableNotificationContent()
        content.title = localizedName
        content.body = R.string.localizable.group_call_has_been_declined()
        content.sound = .mixin
        content.categoryIdentifier = NotificationCategoryIdentifier.call
        let request = UNNotificationRequest(
            identifier: messageId,
            content: content,
            trigger: nil,
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
    
    /// Replaces the previous one with the same `messageID`. `.unconfirmed` is delivered after a delay,
    /// so it can be scheduled ahead and removed on success. Others are delivered immediately.
    func requestReplyFailureNotification(
        _ failure: ReplyFailure,
        title: String,
        messageID: String,
        conversationID: String,
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.sound = .mixin
        // Leave `categoryIdentifier` empty to avoid replying inline again
        content.threadIdentifier = conversationID
        content.userInfo = NotificationContentUserInfo(conversationID: conversationID).dictionary
        let trigger: UNNotificationTrigger?
        switch failure {
        case .unconfirmed:
            content.body = R.string.localizable.reply_unconfirmed()
            // Longer than the time given by the system to handle a notification response
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: 45, repeats: false)
        case .notSent:
            content.body = R.string.localizable.reply_not_sent()
            trigger = nil
        case .failed:
            content.body = R.string.localizable.reply_failed()
            trigger = nil
        }
        let request = UNNotificationRequest(
            identifier: "reply-failure-" + messageID,
            content: content,
            trigger: trigger,
        )
        try? await UNUserNotificationCenter.current().add(request)
    }
    
    func removeReplyFailureNotification(messageID: String) {
        UNUserNotificationCenter.current().removeNotifications(withIdentifiers: ["reply-failure-" + messageID])
    }
    
    func requestInAppNotification(
        messageID: String,
        conversationID: String,
        source: String,
        silent: Bool,
        client: MixinClient,
    ) async {
        guard conversationID != UIApplication.shared.currentConversationId() else {
            return
        }
        guard let message = try? await client.messages.fetchItem(id: messageID) else {
            return
        }
        let isPendingMessage = source == BlazeMessage.Action.listPendingMessages.rawValue
        if isPendingMessage,
           let createdAt = Date(rfc3339: message.createdAt),
           abs(createdAt.timeIntervalSinceNow) >= 60
        {
            return
        }
        guard message.status == MessageStatus.delivered.rawValue else {
            return
        }
        guard message.userId != client.userID else {
            return
        }
        let availableCategorySuffices = ["_TEXT", "_IMAGE", "_STICKER", "_CONTACT", "_DATA", "_VIDEO", "_LIVE", "_AUDIO", "_POST", "_LOCATION", "_TRANSCRIPT"]
        let isCategoryAvailable = availableCategorySuffices.contains(where: message.category.hasSuffix(_:))
            || ["SYSTEM_ACCOUNT_SNAPSHOT", "SYSTEM_SAFE_SNAPSHOT", "SYSTEM_SAFE_INSCRIPTION"].contains(message.category)
        guard isCategoryAvailable else {
            return
        }
        guard let conversation = try? await client.conversations.fetchItem(id: conversationID),
              conversation.status == ConversationStatus.success.rawValue
        else {
            return
        }
        let isMentioned = message.mentions?[client.identityNumber] != nil
        guard !conversation.isMuted || isMentioned else {
            return
        }
        var ownerUser: UserItem?
        if conversation.category == ConversationCategory.contact.rawValue {
            guard let user = try? await client.users.fetchItem(id: message.userId) else {
                return
            }
            let account = await client.account
            if account.receiveMessageSource == ReceiveMessageSource.contacts.rawValue,
               user.relationship != User.Relationship.friend.rawValue
            {
                return
            }
            ownerUser = user
        }
        // The conversation may be opened, or the session may be replaced during the reads above
        guard !Task.isCancelled, conversationID != UIApplication.shared.currentConversationId() else {
            return
        }
        AppDelegate.current.updateApplicationIconBadgeNumber()
        let content = UNMutableNotificationContent(
            message: message,
            ownerUser: ownerUser,
            conversation: conversation,
            currentUserID: client.userID,
            showMessagePreview: client.userDefaults.user[.showMessagePreviewInNotification],
            silent: silent,
        )
        let request = UNNotificationRequest(
            identifier: messageID,
            content: content,
            trigger: nil,
        )
        try? await UNUserNotificationCenter.current().add(request)
    }
    
}

// MARK: - UNUserNotificationCenterDelegate
extension NotificationManager: UNUserNotificationCenterDelegate {
    
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let userInfo = NotificationContentUserInfo(dictionary: notification.request.content.userInfo)
        if let conversationId = userInfo.conversationID, !conversationId.isEmpty, conversationId == UIApplication.shared.currentConversationId() {
            completionHandler([])
            return
        }
        if let uuid = UUID(uuidString: notification.request.identifier),
           AppDelegate.current.sessionHost.signedInSession?.calls.hasHandledCall(uuid: uuid) == true
        {
            completionHandler([])
            return
        }
        // TODO: Show notification muted messages with `list` only?
        completionHandler([.list, .banner, .sound])
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            center.removeNotifications(withIdentifiers: [notification.request.identifier])
        }
    }
    
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let rawUserInfo = response.notification.request.content.userInfo
        let userInfo = NotificationContentUserInfo(dictionary: rawUserInfo)
        guard let conversationId = userInfo.conversationID else {
            completionHandler()
            return
        }
        if response.actionIdentifier == NotificationActionIdentifier.reply {
            guard let userText = (response as? UNTextInputNotificationResponse)?.userText else {
                completionHandler()
                return
            }
            let trimmedUserText = userText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedUserText.isEmpty else {
                completionHandler()
                return
            }
            let replyMessageID = UUID().uuidString.lowercased()
            let notificationTitle = response.notification.request.content.title
            guard let conversationCategory = userInfo.conversationCategory,
                  let messageId = userInfo.messageID
            else {
                // Raw content from the server, NSE was unable to process it
                Task { @MainActor in
                    await requestReplyFailureNotification(
                        .failed,
                        title: notificationTitle,
                        messageID: replyMessageID,
                        conversationID: conversationId,
                    )
                    completionHandler()
                }
                return
            }
            let ownerUser = userInfo.owner.map(UserItem.createUser(from:))
            let recipient: Reply.Recipient? = if conversationCategory == ConversationCategory.group.rawValue {
                .group
            } else if let ownerUser {
                ownerUser.isBot ? .bot(id: ownerUser.userId) : .contact(id: ownerUser.userId)
            } else {
                nil
            }
            guard let recipient else {
                Task { @MainActor in
                    await requestReplyFailureNotification(
                        .failed,
                        title: notificationTitle,
                        messageID: replyMessageID,
                        conversationID: conversationId,
                    )
                    completionHandler()
                }
                return
            }
            let reply = Reply(
                messageID: replyMessageID,
                conversationID: conversationId,
                recipient: recipient,
                text: trimmedUserText,
                quoteMessageID: messageId,
            )
            Task { @MainActor in
                await AppDelegate.current.sessionHost.sendNotificationReply(
                    reply,
                    notificationTitle: notificationTitle,
                )
                // The system may suspend the app once this is called
                completionHandler()
            }
        } else if let aps = rawUserInfo["aps"] as? [String: AnyHashable?], let alert = aps["alert"] as? [String: AnyHashable?], let key = alert["loc-key"] as? String, key == "alert_key_contact_audio_call_message" {
            Task { @MainActor in
                await AppDelegate.current.sessionHost.signedInSession?.calls.handleCallNotificationTap()
            }
            completionHandler()
        } else {
            let sceneDelegate = UIApplication.shared.firstWindowScene?.delegate as? SceneDelegate
            sceneDelegate?.openConversation(id: conversationId)
            completionHandler()
        }
    }
    
    func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
        
    }
    
}

// MARK: - Callback
extension NotificationManager {
    
    @MainActor @objc private func applicationDidBecomeActive(_ notification: Notification) {
        UNUserNotificationCenter.current().removeAllNotifications()
        guard let notificationWasAuthorized = notificationWasAuthorized, !notificationWasAuthorized else {
            return
        }
        guard AppDelegate.current.sessionHost.signedInClient != nil else {
            return
        }
        UNUserNotificationCenter.current().getNotificationSettings { (settings) in
            let isAuthorized = [.authorized, .provisional].contains(settings.authorizationStatus)
            if isAuthorized {
                DispatchQueue.main.async {
                    PushNotificationDiagnostic.global.token = .requested(Date())
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
        }
    }
    
}

// MARK: - Authorization
extension NotificationManager {
    
    func getAuthorized(completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                switch settings.authorizationStatus {
                case .authorized, .provisional, .ephemeral:
                    completion(true)
                case .notDetermined, .denied:
                    completion(false)
                @unknown default:
                    completion(false)
                }
            }
        }
    }
    
    func getAuthorized() async -> Bool {
        await withCheckedContinuation { continuation in
            getAuthorized { isAuthorized in
                continuation.resume(returning: isAuthorized)
            }
        }
    }
    
}

extension UNUserNotificationCenter {
    
    func removeNotifications(withIdentifiers identifiers: [String]) {
        removePendingNotificationRequests(withIdentifiers: identifiers)
        removeDeliveredNotifications(withIdentifiers: identifiers)
    }
    
    func removeAllNotifications() {
        removeAllDeliveredNotifications()
        removeAllPendingNotificationRequests()
    }
    
}
