import UIKit
import MessagingEngine
import MixinClient

class PinMessageViewModel: MessageViewModel {
    
    enum LabelInsets {
        static let horizontal: CGFloat = 16
        static let vertical: CGFloat = 16
    }
    
    private static let paragraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.alignment = .center
        return style.copy() as! NSParagraphStyle
    }()
    
    let text: String
    let isPinnedText: Bool
    
    init(message: MessageItem, fonts: MessageFontSet.Snapshot, userID: String?) {
        isPinnedText = TransferPinAction.isPinnedText(item: message)
        text = TransferPinAction.pinMessage(item: message, currentUserID: userID)
        super.init(message: message, fonts: fonts)
        backgroundImage = R.image.ic_chat_bubble_system()
    }
    
    override func layout(width: CGFloat, style: MessageViewModel.Style) {
        super.layout(width: width, style: style)
        cellHeight = fonts.systemMessage.lineHeight
            + LabelInsets.vertical
            + bottomSeparatorHeight
    }
    
}
