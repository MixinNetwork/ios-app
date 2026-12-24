import UIKit
import MixinClient

final class AppUserSearchResult: SearchResult {
    
    let user: User
    
    private let keyword: String
    
    init(user: User, keyword: String) {
        self.user = user
        self.keyword = keyword
        let badgeImage: UIImage? = if let badge = user.membership?.unexpiredPlan?.contactBadge {
            badge
        } else if user.isVerified {
            R.image.badge_user_verified_small()
        } else if user.isBot {
            R.image.badge_app_small()
        } else {
            nil
        }
        super.init(
            iconUrl: user.avatarURL ?? "",
            badgeImage: badgeImage,
            superscript: nil,
        )
    }
    
    override func updateTitleAndDescription() {
        title = SearchResult.attributedText(text: user.fullName ?? "",
                                            textAttributes: SearchResult.titleAttributes,
                                            keyword: keyword,
                                            keywordAttributes: SearchResult.highlightedTitleAttributes)
        description = SearchResult.attributedText(text: user.identityNumber,
                                                  textAttributes: SearchResult.largerDescriptionAttributes,
                                                  keyword: keyword,
                                                  keywordAttributes: SearchResult.highlightedLargerDescriptionAttributes)
    }
    
}
