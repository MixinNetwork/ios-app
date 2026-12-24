import UIKit
import MixinClient

final class QuickAccessSearchResult {
    
    enum Content {
        case number(String)
        case link(url: URL, verbatim: String)
    }
    
    private static let idOrPhoneCharacterSet = Set("+0123456789")
    
    let content: Content
    
    @Published private(set) var isBusy: Bool = false
    
    private var searchNumberRequest: Task<Void, Never>? {
        didSet {
            isBusy = searchNumberRequest != nil
        }
    }
    
    init?(keyword: String) {
        let number: String? = {
            guard keyword.count >= 4 else {
                return nil
            }
            guard Self.idOrPhoneCharacterSet.isSuperset(of: keyword) else {
                return nil
            }
            if keyword.contains("+") {
                if PhoneNumberValidator.global.isValid(keyword) {
                    return keyword
                } else {
                    return nil
                }
            } else {
                return keyword
            }
        }()
        
        let link: (URL, String)? = {
            var link: (URL, String)?
            Link.detector.enumerateMatches(in: keyword, options: []) { match, _, stop in
                guard let match = match, let url = match.url else {
                    return
                }
                let verbatim = (keyword as NSString).substring(with: match.range)
                link = (url, verbatim)
                stop.pointee = ObjCBool(true)
            }
            return link
        }()
        
        if keyword.isEmpty {
            return nil
        } else if let number = number {
            self.content = .number(number)
        } else if let link = link {
            self.content = .link(url: link.0, verbatim: link.1)
        } else {
            return nil
        }
    }
    
    @MainActor
    func performQuickAccess(session: SignedInSession, completion: @escaping (UserItem?) -> Void) {
        switch content {
        case let .number(number):
            let client = session.client
            cancelPreviousPerformRequest()
            searchNumberRequest = Task { [weak self] in
                defer {
                    if !Task.isCancelled {
                        self?.searchNumberRequest = nil
                    }
                }
                do {
                    let response = try await client.http.searchUser(keyword: number)
                    try Task.checkCancellation()
                    try await client.users.upsertProfiles([response])
                    let user = try await client.users.fetchItem(id: response.userID)
                    try Task.checkCancellation()
                    completion(user?.isCreatedByMessenger == true ? user : nil)
                } catch {
                    guard !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) else {
                        return
                    }
                    let text: String
                    switch error {
                    case HTTPClient.HTTPClientError.response(.notFound):
                        text = R.string.localizable.user_not_found()
                    default:
                        text = error.localizedDescription
                    }
                    showAutoHiddenHud(style: .error, text: text)
                    completion(nil)
                }
            }
        case let .link(url, _):
            let isOpened = session.urlRouter.open(url, from: .other)
            if !isOpened, let navigationController = UIApplication.shared.homeNavigationController {
                let context = MixinWebContext(
                    conversationID: "",
                    initialURL: url,
                    saveAsRecentSearch: true
                )
                navigationController.pushWebViewController(context: context)
            }
            completion(nil)
        }
    }
    
    func cancelPreviousPerformRequest() {
        searchNumberRequest?.cancel()
        searchNumberRequest = nil
    }
    
}
