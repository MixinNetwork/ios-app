import UIKit
import MixinClient

class DataMessageViewModel: CardMessageViewModel, AttachmentLoadingViewModel {
    
    override class var supportsQuoting: Bool {
        true
    }
    
    override class var isContentWidthLimited: Bool {
        false
    }
    
    let isListPlayable: Bool
    
    var transcriptId: String? {
        didSet {
            updateOperationButtonStyle()
        }
    }
    var progress: Double?
    var operationButtonStyle: NetworkOperationButton.Style = .finished(showPlayIcon: false)
    
    var showPlayIconOnMediaStatusDone: Bool {
        isListPlayable && transcriptId == nil
    }
    
    override init(message: MessageItem, fonts: MessageFontSet.Snapshot) {
        isListPlayable = message.isListPlayable
        super.init(message: message, fonts: fonts)
        updateOperationButtonStyle()
    }
    
    override func layout(width: CGFloat, style: MessageViewModel.Style) {
        contentWidth = 240
        super.layout(width: width, style: style)
        layoutQuotedMessageIfPresent()
    }
    
    
}

extension DataMessageViewModel: SharedMediaItem {
    
    var messageId: String {
        return message.messageId
    }
    
    var createdAt: String {
        return message.createdAt
    }
    
}
