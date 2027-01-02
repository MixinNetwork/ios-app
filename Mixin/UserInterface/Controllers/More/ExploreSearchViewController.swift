import UIKit
import MixinClient

protocol ExploreSearchViewController {
    var session: SignedInSession { get }
    var searchTextField: UITextField! { get }
}

extension ExploreSearchViewController where Self: UIViewController {
    
    var trimmedKeyword: String? {
        guard let text = searchTextField.text else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return nil
        } else {
            return trimmed
        }
    }
    
    var exploreViewController: ExploreMoreViewController? {
        navigationController?.viewControllers.first(where: { $0 is ExploreMoreViewController }) as? ExploreMoreViewController
    }
    
    func pushTokenViewController(assetID: String) {
        let session = self.session
        Task { @MainActor [weak navigationController] in
            guard let token = try? await session.client.tokenItem(assetID: assetID),
                  let navigationController
            else {
                return
            }
            let viewController = MixinTokenViewController(session: session, token: token)
            navigationController.pushViewController(viewController, animated: true)
            session.client.userDefaults.user.insertRecentSearch(.mixinToken(assetID: token.assetID))
        }
    }
    
    func pushConversationViewController(userItem: UserItem) {
        guard let navigationController else {
            return
        }
        let vc = ConversationViewController.instance(session: session, ownerUser: userItem)
        navigationController.pushViewController(vc, animated: true)
        session.client.userDefaults.user.insertRecentSearch(.app(userID: userItem.userId))
    }
    
    func presentDapp(app: Web3Dapp) {
        guard let navigationController = navigationController as? HomeNavigationController else {
            return
        }
        let context = MixinWebContext(conversationID: "", initialURL: app.homeURL)
        navigationController.pushWebViewController(context: context)
        session.client.userDefaults.user.insertRecentSearch(.dapp(name: app.name))
    }
    
}
