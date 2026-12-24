import Foundation
import MixinClient

struct RecipientSearchItem: Sendable {
    
    let conversationID: String
    let name: String
    let avatarURL: URL?
    let user: User?
    
    init(conversationID: String, user: User) {
        self.conversationID = conversationID
        self.name = user.fullName ?? user.identityNumber
        self.avatarURL = user.avatarURL.flatMap(URL.init(string:))
        self.user = user
    }
    
    init(group: Conversation, iconsURL: URL) {
        conversationID = group.conversationID
        name = group.name ?? ""
        user = nil
        if let icon = group.iconURL, AttachmentStorageLocation.isSafePathComponent(icon) {
            avatarURL = iconsURL.appendingPathComponent(icon)
        } else if let icon = group.iconURL, let url = URL(string: icon),
                  url.scheme == "https" || url.scheme == "http" {
            avatarURL = url
        } else {
            avatarURL = nil
        }
    }
    
    static func load(
        account: Account,
        container: AppGroupContainer,
        userStore: UserStore,
    ) async throws -> (chats: [Self], contacts: [Self]) {
        let iconsURL = container.groupIconsURL(identityNumber: account.identityNumber)
        let conversations = try await userStore.conversations.fetchAll()
        let contacts = try await userStore.users.fetchContacts()
        // Chats can also belong to users outside the address book.
        let owners = try await userStore.read { db in
            try User.fetchAll(
                db,
                sql: """
                SELECT * FROM users WHERE user_id IN (
                    SELECT owner_id FROM conversations WHERE category = 'CONTACT'
                )
                """,
            )
        }
        let users = Dictionary(uniqueKeysWithValues: owners.map { ($0.userID, $0) })
        let chats = conversations.compactMap { conversation -> Self? in
            guard conversation.status != ConversationStatus.quit.rawValue else {
                return nil
            }
            switch ConversationCategory(rawValue: conversation.category ?? "") {
            case .contact:
                guard let ownerID = conversation.ownerID, let owner = users[ownerID] else {
                    return nil
                }
                return Self(conversationID: conversation.conversationID, user: owner)
            case .group:
                return Self(group: conversation, iconsURL: iconsURL)
            case nil:
                return nil
            }
        }
        return (chats, contacts.map { user in
            let id = UUID.uniqueObjectIDString(sorting: [account.userID, user.userID])
            return Self(conversationID: id, user: user)
        })
    }
    
    func matches(lowercasedKeyword keyword: String) -> Bool {
        name.lowercased().contains(keyword)
            || user?.phone?.contains(keyword) == true
            || user?.identityNumber.contains(keyword) == true
    }
    
}
