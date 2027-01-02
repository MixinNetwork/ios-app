import UIKit
import MixinClient

class ContactMessageViewModel: CardMessageViewModel {
    
    static let titleSpacing: CGFloat = 6
    
    override class var supportsQuoting: Bool {
        true
    }
    
    let verifiedImage: UIImage?
    
    override init(message: MessageItem, fonts: MessageFontSet.Snapshot) {
        verifiedImage = UserBadgeIcon.smallImage(
            membership: message.sharedUserMembership,
            isVerified: message.sharedUserIsVerified ?? false,
            identityNumber: message.sharedUserIdentityNumber
        )
        super.init(message: message, fonts: fonts)
    }
    
    override func layout(width: CGFloat, style: MessageViewModel.Style) {
        let fullnameWidth = ((message.sharedUserFullName ?? "") as NSString)
            .size(withAttributes: [NSAttributedString.Key.font: fonts.cardTitle])
            .width
        let iconWidth: CGFloat = {
            if let image = verifiedImage {
                return ContactMessageViewModel.titleSpacing + image.size.width
            } else {
                return 0
            }
        }()
        let idWidth = ((message.sharedUserIdentityNumber ?? "") as NSString)
            .size(withAttributes: [NSAttributedString.Key.font: fonts.cardSubtitle])
            .width
        contentWidth = Self.leftViewSideLength
            + Self.spacing
            + ceil(max(fullnameWidth + iconWidth, idWidth))
        super.layout(width: width, style: style)
    }
    
}
