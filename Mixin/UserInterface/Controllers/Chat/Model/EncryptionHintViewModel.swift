import UIKit
import MixinClient

class EncryptionHintViewModel: SystemMessageViewModel {
    
    init(message: MessageItem, fonts: MessageFontSet.Snapshot) {
        super.init(message: message, fonts: fonts, text: message.content ?? "")
        backgroundImage = R.image.ic_chat_bubble_encryption()
    }
    
}
