import MessagingEngine
import UIKit
import MixinClient

final class TranscriptPreviewViewController: StaticMessagesViewController {
    
    let transcriptMessage: MessageItem
    
    init(session: SignedInSession, transcriptMessage: MessageItem) {
        self.transcriptMessage = transcriptMessage
        let audioManager = StaticAudioMessagePlayingManager(
            client: session.client,
            transcriptID: transcriptMessage.messageId,
        )
        super.init(session: session, conversationId: transcriptMessage.conversationId, audioManager: audioManager)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard/Xib not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(messageFontsDidChange),
            name: MessageFontSet.didChange,
            object: session.messageFonts,
        )
        factory.delegate = self
        titleLabel.text = R.string.localizable.transcript()
        reloadData()
    }
    
    @objc private func messageFontsDidChange() {
        reloadData()
    }
    
    override func attachmentURL(withFilename filename: String) -> URL? {
        return client.attachments.transcriptFileURL(transcriptID: transcriptMessage.messageId, filename: filename)
    }
    
    override func contextMenuActions(for viewModel: MessageViewModel) -> [UIAction]? {
        if viewModel.message.category.hasSuffix("_STICKER"), let stickerId = viewModel.message.stickerId {
            var actions = super.contextMenuActions(for: viewModel) ?? []
            let addStickerAction = UIAction(title: R.string.localizable.add_to_stickers(), image: R.image.conversation.ic_action_add_to_sticker()) { _ in
                self.addSticker(stickerId: stickerId)
            }
            actions.append(addStickerAction)
            return actions
        } else {
            return super.contextMenuActions(for: viewModel)
        }
    }
    
    override func conversationDidChange(_ event: MessagingEvent) {
        super.conversationDidChange(event)
        switch event {
        case let .messageRecalled(id, _, _) where id == transcriptMessage.messageId:
            presentingViewController?.dismiss(animated: true)
        case let .messagesExpired(_, ids) where ids.contains(transcriptMessage.messageId),
             let .messagesDeleted(_, ids) where ids.contains(transcriptMessage.messageId):
            presentingViewController?.dismiss(animated: true)
        case let .transcriptMediaStatusUpdated(id, messageId, mediaStatus, mediaUrl) where id == transcriptMessage.messageId:
            if let indexPath = self.indexPath(where: { $0.messageId == messageId }), let viewModel = viewModel(at: indexPath) {
                if let mediaUrl {
                    viewModel.message.mediaUrl = mediaUrl
                }
                if let viewModel = viewModel as? AttachmentLoadingViewModel {
                    viewModel.mediaStatus = mediaStatus.rawValue
                }
                if let viewModel = viewModel as? PhotoRepresentableMessageViewModel {
                    viewModel.update(mediaUrl: viewModel.message.mediaUrl,
                                     mediaSize: viewModel.message.mediaSize,
                                     mediaDuration: viewModel.message.mediaDuration)
                } else if viewModel is AudioMessageViewModel || viewModel is DataMessageViewModel {
                    if let mediaUrl = mediaUrl {
                        viewModel.message.mediaUrl = mediaUrl
                    }
                }
                if let cell = tableView.cellForRow(at: indexPath) as? MessageCell {
                    cell.render(viewModel: viewModel)
                }
            }
        default:
            break
        }
    }
    
}

// MARK: - MessageViewModelFactoryDelegate
extension TranscriptPreviewViewController: MessageViewModelFactoryDelegate {
    
    func messageViewModelFactory(_ factory: MessageViewModelFactory, showUsernameForMessageIfNeeded message: MessageItem) -> Bool {
        message.userId != client.userID
    }
    
    func messageViewModelFactory(_ factory: MessageViewModelFactory, isMessageForwardedByBot message: MessageItem) -> Bool {
        false
    }
    
    func messageViewModelFactory(_ factory: MessageViewModelFactory, updateViewModelForPresentation viewModel: MessageViewModel) {
        if let viewModel = viewModel as? AttachmentLoadingViewModel {
            viewModel.transcriptId = transcriptMessage.messageId
        }
    }
    
    func messageViewModelFactoryCanEditExpiration(_ factory: MessageViewModelFactory) -> Bool {
        false
    }
    
}

// MARK: - Helper
extension TranscriptPreviewViewController {
    
    private func addSticker(stickerId: String) {
        session.stickers.addFavorite(id: stickerId)
    }
    
    private func reloadData() {
        let layoutWidth = view.bounds.width
        Task { [weak self] in
            guard let self = self else {
                return
            }
            let transcriptId = self.transcriptMessage.messageId
            guard let items = try? await client.transcriptMessages.fetchItems(
                id: transcriptId,
                messageID: nil,
            ) else {
                return
            }
            let (dates, viewModels) = self.categorizedViewModels(with: items, fits: layoutWidth)
            DispatchQueue.main.async {
                self.dates = dates
                self.viewModels = viewModels
                self.tableView.reloadData()
            }
        }
    }
    
}
