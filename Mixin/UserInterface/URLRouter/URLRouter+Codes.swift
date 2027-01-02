import UIKit
import MixinClient

extension URLRouter {
    
    func resolveScheme(_ id: String, from source: Source) {
        withProgress {
            var visited: Set<String> = []
            var code = id
            while visited.insert(code).inserted {
                let scheme = try await session.client.http.scheme(id: code)
                try Task.checkCancellation()
                guard home != nil else {
                    return
                }
                if case .code(let next) = SafeURL(url: scheme.target, logger: session.client.logs.general) {
                    code = next
                } else {
                    open(scheme.target, from: source)
                    return
                }
            }
            throw RouteError(R.string.localizable.unrecognized_codes())
        }
    }
    
    func openCode(id: String, webContext: MixinWebContext?) -> Bool {
        guard UUID(uuidString: id) != nil else {
            return false
        }
        withProgress {
            let client = session.client
            let code: QRCodeResponse
            do {
                code = try await client.http.code(id: id)
            } catch HTTPClient.HTTPClientError.response(.notFound) {
                throw RouteError(R.string.localizable.unrecognized_codes())
            }
            if let response = code.user {
                try await client.users.upsertProfiles([response])
                let user = try await client.localOrRemoteUser(id: response.userID)
                home?.presentUserProfile(user, refresh: true)
            } else if let authorization = code.authorization {
                guard let presenter = home?.topPresentedViewController, !(presenter is AuthorizationWindow) else {
                    return
                }
                let app = webContext?.appEnvironment?.app ?? authorization.app
                client.logs.general.info(category: "Authorization", message: "Presenting authorization for \(app.appNumber)")
                let window = AuthorizationWindow(session: session, authInfo: authorization)
                presenter.present(window, animated: true)
            } else if let response = code.conversation {
                let conversation = ConversationItem(response: response)
                if response.participants.contains(where: { $0.userID == client.userID }) {
                    if try await client.conversations.fetchItem(id: response.conversationID)?.status != ConversationStatus.success.rawValue {
                        try await client.withMessaging { engine in
                            try await engine.saveConversation(response)
                        }
                    }
                    let controller = ConversationViewController.instance(session: session, conversation: conversation)
                    navigationController?.pushViewController(afterRoot: controller)
                } else {
                    let ids = response.participants.prefix(4).map(\.userID)
                    let users = try await client.http.fetchUsers(ids: ids)
                    _ = try await client.localOrRemoteUser(id: response.creatorID)
                    home?.presentGroupPreview(
                        conversation: conversation,
                        codeID: id,
                        participants: users.map {
                            .init(userId: $0.userID, userFullName: $0.fullName, userAvatarUrl: $0.avatarURL)
                        },
                        participantCount: response.participants.count,
                    )
                }
            } else if let multisig = code.multisig {
                let asset = try await resolveLegacyAsset(id: multisig.assetId)
                let users = try await resolveUsers(Array(Set(multisig.senders + multisig.receivers)))
                let senderIDs = Set(multisig.senders)
                let receiverIDs = Set(multisig.receivers)
                let senders = users.filter { senderIDs.contains($0.userId) }
                let receivers = users.filter { receiverIDs.contains($0.userId) }
                let action = MultisigAction(string: multisig.action)
                let error: String?
                if action == .sign && multisig.state == MultisigState.signed.rawValue {
                    error = R.string.localizable.multisig_state_signed()
                } else if action == .revoke && multisig.state == MultisigState.unlocked.rawValue {
                    error = R.string.localizable.multisig_state_unlocked()
                } else {
                    error = nil
                }
                PayWindow.instance(session: session).render(
                    asset: asset,
                    action: .multisig(multisig: multisig, senders: senders, receivers: receivers),
                    amount: multisig.amount,
                    memo: "",
                    error: error,
                ).presentPopupControllerAnimated()
            } else if let collectible = code.collectible {
                let token: CollectibleToken = try await client.http.request(
                    method: .get,
                    path: "/collectibles/tokens/\(collectible.tokenId)",
                )
                let users = try await resolveUsers(Array(Set(collectible.senders + collectible.receivers)))
                let senderIDs = Set(collectible.senders)
                let receiverIDs = Set(collectible.receivers)
                let senders = users.filter { senderIDs.contains($0.userId) }
                let receivers = users.filter { receiverIDs.contains($0.userId) }
                let error: String?
                if collectible.action == CollectibleAction.sign.rawValue && collectible.state == CollectibleState.signed.rawValue {
                    error = R.string.localizable.multisig_state_signed()
                } else if collectible.action == CollectibleAction.unlock.rawValue && collectible.state == CollectibleState.unlocked.rawValue {
                    error = R.string.localizable.multisig_state_unlocked()
                } else {
                    error = nil
                }
                PayWindow.instance(session: session).render(
                    token: token,
                    action: .collectible(collectible: collectible, senders: senders, receivers: receivers),
                    amount: collectible.amount,
                    memo: "",
                    error: error,
                ).presentPopupControllerAnimated()
            } else if let payment = code.payment {
                let asset = try await resolveLegacyAsset(id: payment.assetId)
                let users = try await resolveUsers(payment.receivers)
                let receiverIDs = Set(payment.receivers)
                let receivers = users.filter { receiverIDs.contains($0.userId) }
                let error = payment.status == PaymentStatus.paid.rawValue ? R.string.localizable.pay_paid() : ""
                let action: PayWindow.PinAction
                if receivers.count == 1 {
                    action = .transfer(trackId: payment.traceId, user: receivers[0], fromWeb: false, returnTo: nil)
                } else {
                    action = .payment(payment: payment, receivers: receivers)
                }
                PayWindow.instance(session: session).render(
                    asset: asset,
                    action: action,
                    amount: payment.amount,
                    memo: payment.memo,
                    error: error,
                ).presentPopupControllerAnimated()
            }
        }
        return true
    }
    
    func openDesktopLogin(id: String, publicKey: String) {
        let desktop = DesktopSessionValidationViewController(session: session, intent: .login(id: id, publicKey: publicKey))
        desktop.onSuccess = {
            showAutoHiddenHud(style: .notification, text: R.string.localizable.logined())
        }
        navigationController?.present(
            AuthenticationViewController(session: session, intent: desktop),
            animated: true,
        )
    }
    
}
