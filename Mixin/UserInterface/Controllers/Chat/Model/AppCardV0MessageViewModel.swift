import UIKit
import MixinClient

final class AppCardV0MessageViewModel: CardMessageViewModel, TitledCardContentWidthCalculable {
    
    let content: AppCardData.V0Content?
    
    init(message: MessageItem, fonts: MessageFontSet.Snapshot, content: AppCardData.V0Content?) {
        self.content = content
        super.init(message: message, fonts: fonts)
    }
    
    override class var bubbleImageSet: BubbleImageSet.Type {
        return AppCardBubbleImageSet.self
    }
    
    override class var leftViewSideLength: CGFloat {
        48
    }
    
    override func layout(width: CGFloat, style: Style) {
        let title, subtitle: String?
        switch message.appCard {
        case .v0(let content):
            (title, subtitle) = (content.title, content.description)
        case .v1(let content):
            assertionFailure("Use V1")
            (title, subtitle) = (content.title, content.description)
        case .none:
            (title, subtitle) = (nil, nil)
        }
        updateContentWidth(title: title,
                           titleFont: fonts.cardTitle,
                           subtitle: subtitle,
                           subtitleFont: fonts.cardSubtitle)
        super.layout(width: width, style: style)
    }
    
}
