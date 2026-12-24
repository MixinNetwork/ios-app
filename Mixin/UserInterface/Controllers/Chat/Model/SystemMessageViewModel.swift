import MixinFoundation
import UIKit
import MessagingEngine
import MixinClient

class SystemMessageViewModel: MessageViewModel {
    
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
    
    var text: String
    
    init(message: MessageItem, fonts: MessageFontSet.Snapshot, text: String) {
        self.text = text
        super.init(message: message, fonts: fonts)
        backgroundImage = R.image.ic_chat_bubble_system()
    }
    
    convenience init(message: MessageItem, fonts: MessageFontSet.Snapshot, userID: String?) {
        let text: String
        let senderIsMe = message.userId == userID
        let senderName = senderIsMe ? R.string.localizable.you() : (message.userFullName ?? "")
        if message.category == MessageCategory.krakenPublish.rawValue {
            text = R.string.localizable.started_group_call(senderName)
        } else if message.category == MessageCategory.krakenCancel.rawValue {
            if senderIsMe {
                text = R.string.localizable.chat_group_call_self_did_not_answer()
            } else {
                text = R.string.localizable.chat_group_call_did_not_answer(senderName)
            }
        } else if message.category == MessageCategory.krakenDecline.rawValue {
            text = R.string.localizable.chat_group_call_decline(senderName)
        } else if message.category == MessageCategory.krakenInvite.rawValue {
            text = R.string.localizable.chat_group_call_invite(senderName)
        } else if message.category == MessageCategory.krakenEnd.rawValue {
            let mediaDuration = Double(message.mediaDuration ?? 0) / millisecondsPerSecond
            let duration = CallDurationFormatter.string(from: mediaDuration) ?? "0"
            text = R.string.localizable.group_call_end_with_duration(duration)
        } else {
            text = SystemConversationAction.getSystemMessage(
                currentUserID: userID,
                actionName: message.actionName,
                userId: message.userId,
                userFullName: message.userFullName ?? "",
                participantId: message.participantUserId,
                participantFullName: message.participantFullName,
                content: message.content,
                style: .summary,
            )
        }
        self.init(message: message, fonts: fonts, text: text)
    }
    
    override func layout(width: CGFloat, style: MessageViewModel.Style) {
        let backgroundImageHorizontalMargin: CGFloat = 76
        let sizeToFit = CGSize(width: width - backgroundImageHorizontalMargin,
                               height: UIView.layoutFittingExpandedSize.height)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: fonts.systemMessage,
            .paragraphStyle: SystemMessageViewModel.paragraphStyle
        ]
        let textRect = (text as NSString).boundingRect(with: sizeToFit,
                                                       options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                       attributes: attrs,
                                                       context: nil)
        super.layout(width: width, style: style)
        cellHeight = textRect.height
            + LabelInsets.vertical
            + bottomSeparatorHeight
    }
    
}
