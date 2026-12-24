import UIKit
import MixinClient

final class MAONameSearchResult: SearchResult {
    
    let keyword: String
    let name: String
    let user: UserItem
    let app: App?
    
    init(keyword: String, name: String, response: UserResponse) {
        var user = UserItem.createUser(
            userId: response.userID,
            fullName: response.fullName,
            identityNumber: response.identityNumber,
            avatarUrl: response.avatarURL,
            appId: response.app?.appID,
            membership: response.membership.map {
                User.Membership(plan: $0.plan.flatMap(User.Membership.Plan.init(rawValue:)), expiredAt: $0.expiredAt)
            },
        )
        user.isVerified = response.isVerified
        user.isScam = response.isScam
        user.appCreatorId = response.app?.creatorID
        self.keyword = keyword
        self.name = name
        self.user = user
        self.app = response.app.map {
            App(
                appId: $0.appID,
                appNumber: $0.appNumber,
                redirectUri: $0.redirectURI,
                name: $0.name,
                iconUrl: $0.iconURL,
                capabilities: $0.capabilities,
                resourcePatterns: $0.resourcePatterns,
                homeUri: $0.homeURI,
                creatorId: $0.creatorID,
                updatedAt: $0.updatedAt,
                category: $0.category ?? "",
            )
        }
        super.init(
            iconUrl: response.avatarURL,
            badgeImage: user.badge?.smallImage,
            superscript: nil,
        )
    }
    
    override func updateTitleAndDescription() {
        title = NSAttributedString(string: user.fullName, attributes: SearchResult.titleAttributes)
        description = {
            let name = NSMutableAttributedString(string: name, attributes: SearchResult.highlightedNormalDescriptionAttributes)
            var suffixAttributes = SearchResult.highlightedNormalDescriptionAttributes
            suffixAttributes[.foregroundColor] = UIColor(displayP3RgbValue: 0xF7A500)
            name.append(NSAttributedString(string: ".mao", attributes: suffixAttributes))
            return name
        }()
    }
    
}
