import MixinClient
import Foundation
import MessagingEngine

protocol MessageViewModelFactoryDelegate: AnyObject {
    func messageViewModelFactory(_ factory: MessageViewModelFactory, showUsernameForMessageIfNeeded message: MessageItem) -> Bool
    func messageViewModelFactory(_ factory: MessageViewModelFactory, isMessageForwardedByBot message: MessageItem) -> Bool
    func messageViewModelFactory(_ factory: MessageViewModelFactory, updateViewModelForPresentation viewModel: MessageViewModel)
    func messageViewModelFactoryCanEditExpiration(_ factory: MessageViewModelFactory) -> Bool
}

class MessageViewModelFactory {
    
    typealias CategorizedViewModels = (dates: [String], viewModels: [String: [MessageViewModel]])
    
    let client: MixinClient
    let messageFonts: MessageFontSet
    
    weak var delegate: MessageViewModelFactoryDelegate?
    
    init(client: MixinClient, messageFonts: MessageFontSet) {
        self.client = client
        self.messageFonts = messageFonts
    }
    
    func viewModels(with messages: [MessageItem], fits layoutWidth: CGFloat) -> CategorizedViewModels {
        var dates = [String]()
        var cataloguedMessages = [String: [MessageItem]]()
        for i in 0..<messages.count {
            let message = messages[i]
            let date = DateFormatter.yyyymmdd.string(fromRFC3339: message.createdAt) ?? ""
            if cataloguedMessages[date] != nil {
                cataloguedMessages[date]!.append(message)
            } else {
                cataloguedMessages[date] = [message]
            }
        }
        dates = cataloguedMessages.keys.sorted(by: <)
        
        var viewModels = [String: [MessageViewModel]]()
        for date in dates {
            let messages = cataloguedMessages[date] ?? []
            for (row, message) in messages.enumerated() {
                let style = self.style(forIndex: row, messages: messages)
                let viewModel = self.viewModel(withMessage: message, style: style, fits: layoutWidth)
                if viewModels[date] != nil {
                    viewModels[date]!.append(viewModel)
                } else {
                    viewModels[date] = [viewModel]
                }
            }
        }
        return (dates: dates, viewModels: viewModels)
    }
    
    func style(forIndex index: Int, messages: [MessageItem]) -> MessageViewModel.Style {
        style(forIndex: index,
              isFirstMessage: index == 0,
              isLastMessage: index == messages.count - 1,
              messageAtIndex: { messages[$0] })
    }
    
    func style(forIndex index: Int, viewModels: [MessageViewModel]) -> MessageViewModel.Style {
        style(forIndex: index,
              isFirstMessage: index == 0,
              isLastMessage: index == viewModels.count - 1,
              messageAtIndex: { viewModels[$0].message })
    }
    
    func style(
        forIndex index: Int,
        isFirstMessage: Bool,
        isLastMessage: Bool,
        messageAtIndex: (Int) -> MessageItem
    ) -> MessageViewModel.Style {
        let message = messageAtIndex(index)
        var style: MessageViewModel.Style = []
        if message.userId != client.userID {
            style = .received
        }
        if isLastMessage
            || messageAtIndex(index + 1).userId != message.userId
            || messageAtIndex(index + 1).isExtensionMessage
            || messageAtIndex(index + 1).isSystemMessage {
            style.insert(.tail)
        }
        if message.category == MessageCategory.extEncryption.rawValue {
            style.insert(.bottomSeparator)
        } else if !isLastMessage && (message.isSystemMessage
                                        || messageAtIndex(index + 1).userId != message.userId
                                        || messageAtIndex(index + 1).isSystemMessage
                                        || messageAtIndex(index + 1).isExtensionMessage) {
            style.insert(.bottomSeparator)
        }
        if delegate?.messageViewModelFactory(self, showUsernameForMessageIfNeeded: message) ?? false {
            if isFirstMessage {
                if !message.isExtensionMessage && !message.isSystemMessage {
                    style.insert(.fullname)
                }
            } else {
                let previousMessageFromDifferentUser = messageAtIndex(index - 1).userId != message.userId
                    || messageAtIndex(index - 1).isExtensionMessage
                    || messageAtIndex(index - 1).isSystemMessage
                if previousMessageFromDifferentUser {
                    style.insert(.fullname)
                }
            }
        }
        if delegate?.messageViewModelFactory(self, isMessageForwardedByBot: message) ?? false {
            style.insert(.forwardedByBot)
        }
        return style
    }
    
    func viewModel(
        withMessage message: MessageItem,
        style: MessageViewModel.Style,
        fits layoutWidth: CGFloat
    ) -> MessageViewModel {
        let fonts = messageFonts.current
        let viewModel: MessageViewModel
        if message.status == MessageStatus.failed.rawValue {
            viewModel = DecryptionFailedMessageViewModel(message: message, fonts: fonts)
        } else if message.status == MessageStatus.unknown.rawValue {
            viewModel = UnknownMessageViewModel(message: message, fonts: fonts)
        } else {
            if message.category.hasSuffix("_TEXT") {
                viewModel = TextMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasSuffix("_IMAGE") {
                viewModel = PhotoMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasSuffix("_STICKER") {
                viewModel = StickerMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasSuffix("_DATA") {
                viewModel = DataMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasSuffix("_VIDEO") {
                viewModel = VideoMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasSuffix("_AUDIO") {
                viewModel = AudioMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasSuffix("_CONTACT") {
                viewModel = ContactMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasSuffix("_LIVE") {
                viewModel = LiveMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasSuffix("_POST") {
                viewModel = PostMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasSuffix("_LOCATION") {
                viewModel = LocationMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasSuffix("_TRANSCRIPT") {
                viewModel = TranscriptMessageViewModel(message: message, fonts: fonts)
            } else if message.category.hasPrefix("WEBRTC_") {
                viewModel = CallMessageViewModel(message: message, fonts: fonts)
            } else if message.category == MessageCategory.systemAccountSnapshot.rawValue {
                viewModel = TransferMessageViewModel(message: message, fonts: fonts)
            } else if message.category == MessageCategory.systemSafeSnapshot.rawValue {
                viewModel = SnapshotMessageViewModel(message: message, fonts: fonts)
            } else if message.category == MessageCategory.systemSafeInscription.rawValue {
                viewModel = InscriptionMessageViewModel(message: message, fonts: fonts)
            } else if message.category == MessageCategory.systemConversation.rawValue {
                if message.actionName == SystemConversationAction.expire.rawValue {
                    viewModel = ExpirationDurationMessageViewModel(
                        userID: client.userID,
                        message: message,
                        fonts: fonts,
                        kind: .settingChange,
                        canEditExpiration: delegate?.messageViewModelFactoryCanEditExpiration(self) ?? false,
                    )
                } else {
                    viewModel = SystemMessageViewModel(message: message, fonts: fonts, userID: client.userID)
                }
            } else if message.category == MessageCategory.appButtonGroup.rawValue {
                viewModel = AppButtonGroupMessageViewModel(message: message, fonts: fonts)
            } else if message.category == MessageCategory.appCard.rawValue {
                switch message.appCard {
                case let .v1(content):
                    viewModel = AppCardV1MessageViewModel(message: message, fonts: fonts, content: content)
                case let .v0(content):
                    viewModel = AppCardV0MessageViewModel(message: message, fonts: fonts, content: content)
                case .none:
                    viewModel = AppCardV0MessageViewModel(message: message, fonts: fonts, content: nil)
                }
            } else if message.category == MessageCategory.messageRecall.rawValue {
                viewModel = RecalledMessageViewModel(message: message, fonts: fonts)
            } else if message.category == MessageCategory.messagePin.rawValue {
                viewModel = PinMessageViewModel(message: message, fonts: fonts, userID: client.userID)
            } else if message.category == MessageCategory.extUnread.rawValue {
                viewModel = MessageViewModel(message: message, fonts: fonts)
                viewModel.cellHeight = 38
            } else if message.category == MessageCategory.extEncryption.rawValue {
                viewModel = EncryptionHintViewModel(message: message, fonts: fonts)
            } else if MessageCategory(rawValue: message.category)?.isKraken == true {
                viewModel = SystemMessageViewModel(message: message, fonts: fonts, userID: client.userID)
            } else {
                viewModel = UnknownMessageViewModel(message: message, fonts: fonts)
            }
        }
        viewModel.client = client
        if let attachment = viewModel as? AttachmentLoadingViewModel {
            attachment.mediaStatus = message.mediaStatus
        }
        viewModel.layout(width: layoutWidth, style: style)
        delegate?.messageViewModelFactory(self, updateViewModelForPresentation: viewModel)
        return viewModel
    }
    
}
