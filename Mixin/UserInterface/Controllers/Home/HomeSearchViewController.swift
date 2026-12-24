import UIKit
import MixinClient

protocol HomeSearchViewController {
    var session: SignedInSession { get }
    var searchTextField: UITextField! { get }
}

extension HomeSearchViewController where Self: UIViewController {
    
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
    
    var homeViewController: HomeViewController? {
        navigationController?.viewControllers.first(where: { $0 is HomeViewController }) as? HomeViewController
    }
    
    var homeNavigationController: UINavigationController? {
        navigationController
    }
    
    func pushViewController(keyword: String?, result: SearchResult) {
        switch result {
        case let result as UserSearchResult where result.user.isCreatedByMessenger:
            let vc = ConversationViewController.instance(session: session, ownerUser: result.user)
            homeNavigationController?.pushViewController(vc, animated: true)
        case let result as ConversationSearchResult:
            let vc = ConversationViewController.instance(session: session, conversation: result.conversation)
            homeNavigationController?.pushViewController(vc, animated: true)
        case let result as MessagesWithinConversationSearchResult:
            let vc = SearchConversationViewController(session: session)
            vc.load(searchResult: result)
            vc.inheritedKeyword = keyword
            navigationController?.pushViewController(vc, animated: true)
        default:
            break
        }
    }
    
    func searchMessageConversations(
        keyword: String,
        limit: Int?,
    ) async throws -> [MessagesWithinConversationSearchResult] {
        let client = session.client
        let matches = try await client.userStore { store in
            try await store.messages.searchConversations(keyword: keyword, limit: limit)
        }
        try Task.checkCancellation()
        return matches.compactMap { match in
            switch ConversationCategory(rawValue: match.category) {
            case .contact:
                return MessagesWithUserSearchResult(
                    conversationId: match.conversationID,
                    name: match.name,
                    iconUrl: match.iconURL,
                    userId: match.userID ?? "",
                    userIsVerified: match.isVerified,
                    userIdentityNumber: match.identityNumber,
                    userMembership: match.membership,
                    relatedMessageCount: match.count,
                    keyword: keyword,
                )
            case .group:
                return MessagesWithGroupSearchResult(
                    conversationId: match.conversationID,
                    name: match.name,
                    iconUrl: match.iconURL,
                    relatedMessageCount: match.count,
                    keyword: keyword,
                )
            default:
                return nil
            }
        }
    }
    
}
