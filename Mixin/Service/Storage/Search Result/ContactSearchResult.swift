import Foundation
import MixinClient

final class ContactSearchResult: SearchResult {
    
    let user: User
    
    private let keyword: String
    
    init(user: User, keyword: String) {
        self.user = user
        self.keyword = keyword
        super.init(iconUrl: user.avatarURL ?? "", badgeImage: nil, superscript: nil)
    }
    
    override func updateTitleAndDescription() {
        title = SearchResult.attributedText(
            text: user.fullName ?? "",
            textAttributes: SearchResult.titleAttributes,
            keyword: keyword,
            keywordAttributes: SearchResult.highlightedTitleAttributes,
        )
        description = SearchResult.description(
            identityNumber: user.identityNumber,
            phoneNumber: user.phone,
            keyword: keyword,
        )
    }
    
}
