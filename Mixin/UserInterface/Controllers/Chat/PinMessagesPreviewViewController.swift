import MessagingEngine
import UIKit
import MixinClient

protocol PinMessagesPreviewViewControllerDelegate: AnyObject {
    func pinMessagesPreviewViewController(_ controller: PinMessagesPreviewViewController, needsShowMessage messageId: String)
}

final class PinMessagesPreviewViewController: StaticMessagesViewController {
    
    weak var delegate: PinMessagesPreviewViewControllerDelegate?
    
    private let isGroup: Bool
    private let unpinAllButtonHeight: CGFloat = 50
    private let additionalBottomInsetWhenUnpinAllIsAvailable: CGFloat = 20
    
    private var showMessageButtons: [MessageCell: UIButton] = [:]
    private var pinnedMessageItems: [MessageItem] = []
    private var ignoresPinMessageChanges = false
    private var canUnpinMessages = false
    
    private weak var bottomBarViewIfAdded: UIView?
    
    init(session: SignedInSession, conversationId: String, isGroup: Bool) {
        self.isGroup = isGroup
        super.init(
            session: session,
            conversationId: conversationId,
            audioManager: StaticAudioMessagePlayingManager(client: session.client, transcriptID: nil),
        )
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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
        reloadData(scrollToBottom: true)
    }
    
    @objc private func messageFontsDidChange() {
        reloadData(scrollToBottom: false)
    }
    
    override func contextMenuActions(for viewModel: MessageViewModel) -> [UIAction]? {
        guard canUnpinMessages else {
            return super.contextMenuActions(for: viewModel)
        }
        var actions = super.contextMenuActions(for: viewModel) ?? []
        let unpinAction = UIAction(title: R.string.localizable.unpin(), image: R.image.conversation.ic_action_unpin()) { (_) in
            self.unpin([viewModel.message])
        }
        actions.append(unpinAction)
        return actions
    }
    
    override func conversationDidChange(_ event: MessagingEvent) {
        super.conversationDidChange(event)
        guard !ignoresPinMessageChanges else {
            return
        }
        switch event {
        case .messagesPinned(conversationId, _, _), .messagesUnpinned(conversationId, _),
             .groupParticipantsChanged(conversationId), .messagesExpired(conversationId, _),
             .messagesDeleted(conversationId, _),
             .messageRecalled(_, conversationId, _):
            reloadData(scrollToBottom: false)
        default:
            break
        }
    }
    
}

// MARK: - Override
extension PinMessagesPreviewViewController {
    
    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        super.tableView(tableView, willDisplay: cell, forRowAt: indexPath)
        guard let cell = cell as? MessageCell, let viewModel = viewModel(at: indexPath) else {
            return
        }
        let showMessageButton: UIButton
        if let button = showMessageButtons[cell] {
            showMessageButton = button
        } else {
            showMessageButton = UIButton()
            showMessageButton.setImage(R.image.ic_pin_right_arrow(), for: .normal)
            showMessageButton.addTarget(self, action: #selector(showMessageAction(_:)), for: .touchUpInside)
            showMessageButtons[cell] = showMessageButton
        }
        let isSentByMe = viewModel.message.userId == client.userID
        let size = CGSize(width: 36, height: 36)
        let origin = CGPoint(x: isSentByMe ? cell.contentFrame.minX - size.width : cell.contentFrame.maxX,
                             y: cell.contentFrame.midY - size.height / 2)
        showMessageButton.frame = CGRect(origin: origin, size: size)
        if isSentByMe {
            showMessageButton.transform = CGAffineTransform(rotationAngle: .pi)
        } else {
            showMessageButton.transform = .identity
        }
        cell.contentView.addSubview(showMessageButton)
    }
    
    override func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        super.tableView(tableView, didEndDisplaying: cell, forRowAt: indexPath)
        guard let cell = cell as? MessageCell, let button = showMessageButtons[cell] else {
            return
        }
        button.removeFromSuperview()
    }
    
}

// MARK: - MessageViewModelFactoryDelegate
extension PinMessagesPreviewViewController: MessageViewModelFactoryDelegate {
    
    func messageViewModelFactory(_ factory: MessageViewModelFactory, showUsernameForMessageIfNeeded message: MessageItem) -> Bool {
        message.userId != client.userID
    }
    
    func messageViewModelFactory(_ factory: MessageViewModelFactory, isMessageForwardedByBot message: MessageItem) -> Bool {
        false
    }
    
    func messageViewModelFactory(_ factory: MessageViewModelFactory, updateViewModelForPresentation viewModel: MessageViewModel) {
        
    }
    
    func messageViewModelFactoryCanEditExpiration(_ factory: MessageViewModelFactory) -> Bool {
        false
    }
    
}

// MARK: - Actions
extension PinMessagesPreviewViewController {
    
    @objc private func unpinAllAction() {
        let controller = UIAlertController(title: R.string.localizable.unpin_all_messages_confirmation(), message: nil, preferredStyle: .alert)
        controller.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        controller.addAction(UIAlertAction(title: R.string.localizable.unpin(), style: .default) { _ in
            self.ignoresPinMessageChanges = true
            self.unpin(self.pinnedMessageItems)
            self.presentingViewController?.dismiss(animated: true, completion: nil)
        })
        present(controller, animated: true, completion: nil)
    }
    
    @objc private func showMessageAction(_ sender: UIButton) {
        let location = tableView.convert(sender.center, from: sender.superview)
        guard let indexPath = tableView.indexPathForRow(at: location) else {
            return
        }
        guard let viewModel = viewModel(at: indexPath) else {
            return
        }
        delegate?.pinMessagesPreviewViewController(self, needsShowMessage: viewModel.message.messageId)
    }
    
    private func unpin(_ items: [MessageItem]) {
        let ids = items.map(\.messageId)
        client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client, conversationId] in
            try await client.withMessaging { engine in
                try await engine.unpinMessages(messageIDs: ids, conversationID: conversationId)
            }
        }
    }
    
}

// MARK: - Helper
extension PinMessagesPreviewViewController {
    
    private func addBottomBarViewIfNeverAdded() {
        guard bottomBarViewIfAdded == nil else {
            return
        }
        
        let button = UIButton()
        button.setTitle(R.string.localizable.unpin_all_messages(), for: .normal)
        button.setTitleColor(R.color.theme(), for: .normal)
        button.titleLabel?.setFont(scaledFor: .systemFont(ofSize: 16), adjustForContentSize: true)
        button.addTarget(self, action: #selector(unpinAllAction), for: .touchUpInside)
        
        let bottomBarView = UIView()
        bottomBarView.backgroundColor = R.color.background()
        bottomBarView.addSubview(button)
        button.snp.makeConstraints { make in
            make.left.right.top.equalToSuperview()
            make.height.equalTo(unpinAllButtonHeight)
            make.bottom.equalTo(bottomBarView.safeAreaLayoutGuide.snp.bottom)
        }
        
        contentView.addSubview(bottomBarView)
        bottomBarView.snp.makeConstraints { make in
            make.left.right.bottom.equalToSuperview()
        }
        bottomBarViewIfAdded = bottomBarView
    }
    
    private func reloadData(scrollToBottom: Bool) {
        let conversationId = self.conversationId
        client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [self] in
            let (pinnedMessageItems, canUnpinMessages) = try await client.readChat { [isGroup, userID = client.userID] db in
                let items = try db.pinned(MessageItem.self, conversationID: conversationId)
                let canUnpin = try !isGroup || db.isAdmin(conversationID: conversationId, userID: userID)
                return (items, canUnpin)
            }
            guard !pinnedMessageItems.isEmpty else {
                presentingViewController?.dismiss(animated: true)
                return
            }
            let (dates, viewModels) = self.categorizedViewModels(with: pinnedMessageItems, fits: self.view.bounds.width)
            DispatchQueue.main.async {
                self.pinnedMessageItems = pinnedMessageItems
                self.titleLabel.text = R.string.localizable.pinned_message_title_count(self.pinnedMessageItems.count)
                self.dates = dates
                self.viewModels = viewModels
                self.tableView.reloadData()
                if scrollToBottom, let indexPath = self.indexPath(where: { $0.messageId == pinnedMessageItems.last?.messageId }) {
                    self.tableView.scrollToRow(at: indexPath, at: .bottom, animated: false)
                }
                self.canUnpinMessages = canUnpinMessages
                if canUnpinMessages {
                    self.addBottomBarViewIfNeverAdded()
                    self.tableView.contentInset.bottom = self.unpinAllButtonHeight
                        + self.additionalBottomInsetWhenUnpinAllIsAvailable
                } else {
                    self.bottomBarViewIfAdded?.removeFromSuperview()
                    self.tableView.contentInset.bottom = 0
                }
            }
        }
        
    }
}
