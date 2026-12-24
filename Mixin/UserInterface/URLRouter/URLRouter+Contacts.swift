import UIKit
import MixinClient

extension URLRouter {
    
    enum AppAction {
        case presentProfile
        case presentHomePage(additionalQueries: [String: String])
        case customerService(
            presentLoginLogsOnLongPressingTitle: Bool,
            reportingTags: [String: String]?,
        )
    }
    
    @discardableResult
    func openApp(userID: String, action: AppAction) -> Bool {
        guard UUID(uuidString: userID) != nil else {
            return false
        }
        withProgress {
            let client = session.client
            var app = try await client.apps.fetch(userID: userID)
            var user = try await client.users.fetchItem(id: userID)
            let refresh = app != nil && user != nil
            if !refresh {
                let response = try await client.http.users(id: userID)
                try await client.users.upsertProfiles([response])
                app = try await client.apps.fetch(userID: userID)
                user = try await client.users.fetchItem(id: userID)
            }
            guard let app, let user else {
                throw RouteError(R.string.localizable.bot_not_found())
            }
            let conversationID = UUID.uniqueObjectIDString(min(userID, client.userID) + max(userID, client.userID))
            switch action {
            case .presentProfile:
                home?.presentUserProfile(user, refresh: refresh)
            case .presentHomePage(let queries):
                navigationController?.pushWebViewController(
                    context: .init(
                        conversationID: conversationID,
                        app: app,
                        isAppVerified: user.isVerified,
                        additionalURLQueries: queries,
                    )
                )
            case .customerService(let showLogs, let tags):
                let context = MixinWebContext(
                    conversationID: conversationID,
                    app: app,
                    isAppVerified: user.isVerified,
                    additionalURLQueries: ["action": "open", "page": "support"],
                )
                home?.presentCustomerService(
                    context: context,
                    presentLoginLogsOnLongPressingTitle: showLogs,
                    reportingTags: tags,
                )
            }
        }
        return true
    }
    
    func openUser(id: String) -> Bool {
        guard UUID(uuidString: id) != nil else {
            return false
        }
        withProgress {
            if let user = try await session.client.users.fetchItem(id: id) {
                home?.presentUserProfile(user, refresh: true)
            } else {
                let user = try await session.client.localOrRemoteUser(id: id)
                home?.presentUserProfile(user, refresh: false)
            }
        }
        return true
    }
    
    func openUser(identityNumber: String) -> Bool {
        guard !identityNumber.isEmpty else {
            return false
        }
        withProgress {
            let client = session.client
            if let id = try await client.users.fetchUserIDs(identityNumbers: [identityNumber]).first,
               let user = try await client.users.fetchItem(id: id) {
                home?.presentUserProfile(user, refresh: true)
            } else {
                let response = try await client.http.searchUser(keyword: identityNumber)
                try await client.users.upsertProfiles([response])
                let user = try await client.localOrRemoteUser(id: response.userID)
                home?.presentUserProfile(user, refresh: false)
            }
        }
        return true
    }
    
    func openConversation(id: String, userID: String?) -> Bool {
        guard UUID(uuidString: id) != nil else {
            return false
        }
        withProgress {
            let client = session.client
            let controller: ConversationViewController
            if let userID, id == UUID.uniqueObjectIDString(min(userID, client.userID) + max(userID, client.userID)) {
                let user = try await client.localOrRemoteUser(id: userID)
                guard user.isCreatedByMessenger else {
                    return
                }
                controller = .instance(session: session, ownerUser: user)
            } else {
                let item: ConversationItem
                if let local = try await client.conversations.fetchItem(id: id) {
                    guard try await client.participants.fetch(conversationID: id, userID: client.userID) != nil else {
                        throw RouteError(R.string.localizable.conversation_not_found())
                    }
                    item = local
                } else {
                    let response = try await client.http.conversations(id: id)
                    guard response.participants.contains(where: { $0.userID == client.userID }) else {
                        throw RouteError(R.string.localizable.conversation_not_found())
                    }
                    try await client.withMessaging { engine in
                        try await engine.saveConversation(response)
                    }
                    item = ConversationItem(response: response)
                }
                controller = .instance(session: session, conversation: item)
            }
            dismissModalPresentations {
                navigationController?.pushViewController(afterRoot: controller)
            }
        }
        return true
    }
    
    func presentPhoneActions(_ number: String) {
        let sheet = UIAlertController(title: number, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.phone_call(), style: .default) { _ in
            if let url = URL(string: "tel://\(number)") {
                UIApplication.shared.open(url)
            }
        })
        sheet.addAction(UIAlertAction(title: R.string.localizable.copy(), style: .default) { _ in
            UIPasteboard.general.string = number
            showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
        })
        sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel))
        home?.present(sheet, animated: true)
    }
    
}
