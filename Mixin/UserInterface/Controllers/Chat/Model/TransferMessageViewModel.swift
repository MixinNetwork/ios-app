import UIKit
import MixinClient

class TransferMessageViewModel: CardMessageViewModel, TitledCardContentWidthCalculable {
    
    let snapshotAmount: String?
    
    override init(message: MessageItem, fonts: MessageFontSet.Snapshot) {
        snapshotAmount = CurrencyFormatter.localizedString(from: message.snapshotAmount, format: .precision, sign: .whenNegative)
        super.init(message: message, fonts: fonts)
    }
    
    override func layout(width: CGFloat, style: Style) {
        updateContentWidth(title: snapshotAmount,
                           titleFont: fonts.transferAmount,
                           subtitle: message.tokenSymbol,
                           subtitleFont: fonts.cardSubtitle)
        super.layout(width: width, style: style)
        if !style.contains(.received) {
            timeFrame.origin.x += statusFrame.width
        }
    }
    
}
