import UIKit
import MixinClient

class UnknownMessageViewModel: TextMessageViewModel {
    
    override var rawContent: String {
        R.string.localizable.message_not_support() + R.string.localizable.learn_more()
    }
    
    override init(message: MessageItem, fonts: MessageFontSet.Snapshot) {
        super.init(message: message, fonts: fonts)
        statusImage = nil
    }
    
    override func linkRanges(from string: String) -> [Link.Range] {
        let location = (R.string.localizable.message_not_support() as NSString).length
        let length = (R.string.localizable.learn_more() as NSString).length
        let range = NSRange(location: location, length: length)
        return [Link.Range(range: range, url: .unsupportedMessage)]
    }
    
}
