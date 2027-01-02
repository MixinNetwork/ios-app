import UIKit
import Intents
import SDWebImage
import SDWebImageLottieCoder
import MixinClient
import MixinReporting
import os

final class ShareRecipientViewController: UIViewController {
    
    private enum Outcome {
        case completed
        case cancelled
        case unavailable
    }
    
    @IBOutlet weak var tableView: UITableView!
    @IBOutlet weak var searchTextField: UITextField!
    @IBOutlet weak var cancelButton: UIButton!
    @IBOutlet weak var loadingView: UIView!
    @IBOutlet weak var sendingLabel: UILabel!
    @IBOutlet weak var searchView: UIView!

    private let headerReuseID = "header"
    
    private var client: ShareExtensionClient?
    private var session: ShareSession?
    private var pendingSession: PendingShareSession?
    private var stagedShare: StagedShare?
    private var work: Task<Void, Never>?
    private var preemption: Task<Void, Never>?
    private var isClosing = false
    private var didEnqueue = false
    
    private var sectionTitles = [String]()
    private var conversations = [[RecipientSearchItem]]()
    private var searchResults = [RecipientSearchItem]()
    private var isSearching = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        sendingLabel.text = R.string.localizable.sending()
        SDImageCodersManager.shared.addCoder(SDImageLottieCoder.shared)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(enterBackground),
            name: .NSExtensionHostDidEnterBackground,
            object: nil,
        )
        work = Task { [self] in
            do {
                try Task.checkCancellation()
                let reporter = ErrorReporting.start(process: .shareExtension)
                let client = try ShareExtensionClient(reporter: reporter)
                self.client = client
                let recipients: (chats: [RecipientSearchItem], contacts: [RecipientSearchItem])?
                switch await client.openSession() {
                case .active(let session):
                    try Task.checkCancellation()
                    self.session = session
                    observePreemption(of: session)
                    recipients = try await RecipientSearchItem.load(
                        account: session.account,
                        container: session.container,
                        userStore: session.userStore,
                    )
                case .lockBusy(let session):
                    try Task.checkCancellation()
                    self.pendingSession = session
                    recipients = try await session.withReadOnlyUserStore { userStore in
                        try await RecipientSearchItem.load(
                            account: session.account,
                            container: session.container,
                            userStore: userStore,
                        )
                    }
                case .degraded(.lockBusy), .degraded(.preemptedByMainApp):
                    finish(.unavailable)
                    recipients = nil
                case .degraded(.protectedDataUnavailable), .degraded:
                    finish(.cancelled)
                    recipients = nil
                }
                if let (chats, contacts) = recipients {
                    try Task.checkCancellation()
                    if let intent = extensionContext?.intent as? INSendMessageIntent,
                       let id = intent.conversationIdentifier,
                       let recipient = chats.first(where: { $0.conversationID == id })
                    {
                        shareAction(conversation: recipient, avatarImage: nil, fromIntent: true)
                        return
                    }
                    if !chats.isEmpty {
                        sectionTitles.append(R.string.localizable.chat_forward_chats())
                        conversations.append(chats)
                    }
                    if !contacts.isEmpty {
                        sectionTitles.append(R.string.localizable.chat_forward_contacts())
                        conversations.append(contacts)
                    }
                    searchView.isHidden = false
                    tableView.isHidden = false
                    cancelButton.setTitle(R.string.localizable.action_cancel(), for: .normal)
                    searchTextField.placeholder = R.string.localizable.search_placeholder_contact()
                    tableView.register(
                        UINib(nibName: "RecipientHeaderView", bundle: nil),
                        forHeaderFooterViewReuseIdentifier: headerReuseID,
                    )
                    tableView.dataSource = self
                    tableView.delegate = self
                    searchTextField.addTarget(
                        self,
                        action: #selector(textFieldEditingChanged(_:)),
                        for: .editingChanged,
                    )
                    tableView.reloadData()
                }
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    Logger().error("Share extension load failed: \(String(describing: error))")
                }
                // The main app may be upgrading the database.
                finish(pendingSession == nil ? .cancelled : .unavailable)
            }
        }
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        finish(stagedShare == nil ? .cancelled : .completed)
    }
    
    @IBAction func cancelAction(_ sender: Any) {
        if let stagedShare, !stagedShare.withdraw() {
            finish(.completed)
        } else {
            finish(.cancelled)
        }
    }
    
    @objc private func enterBackground() {
        client?.interruptForSuspension()
        // Keep the staged share, the user may be switching to the main app to finish it.
        finish(stagedShare == nil ? .cancelled : .completed)
    }
    
    @objc private func textFieldEditingChanged(_ textField: UITextField) {
        let keyword = (textField.text ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        isSearching = !keyword.isEmpty
        var seen = Set<String>()
        searchResults = isSearching ? conversations.joined().filter {
            $0.matches(lowercasedKeyword: keyword) && seen.insert($0.conversationID).inserted
        } : []
        tableView.reloadData()
    }
    
    private func observePreemption(of session: ShareSession) {
        preemption = Task { [weak self] in
            for await reason in session.preemptionEvents() {
                switch reason {
                case .requiresUpdate, .clockSkewed:
                    self?.finish(.cancelled)
                default:
                    self?.finish(.unavailable)
                }
                break
            }
        }
    }
    
    private func finish(_ outcome: Outcome) {
        guard !isClosing else {
            return
        }
        isClosing = true
        view.endEditing(true)
        view.isUserInteractionEnabled = false
        work?.cancel()
        preemption?.cancel()
        session = nil
        pendingSession = nil
        Task {
            await client?.close()
            client = nil
            switch didEnqueue ? .completed : outcome {
            case .completed:
                extensionContext?.completeRequest(returningItems: nil)
            case .cancelled:
                extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            case .unavailable:
                searchView.isHidden = true
                tableView.isHidden = true
                loadingView.isHidden = true
                conversations.removeAll()
                searchResults.removeAll()
                tableView.reloadData()
                let placeholder = ShareUnavailableViewController(share: stagedShare)
                addChild(placeholder)
                placeholder.view.frame = view.bounds
                placeholder.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                view.addSubview(placeholder.view)
                placeholder.didMove(toParent: self)
                view.isUserInteractionEnabled = true
            }
        }
    }
    
    private func shareAction(
        conversation: RecipientSearchItem,
        avatarImage: UIImage?,
        fromIntent: Bool,
    ) {
        guard session != nil || pendingSession != nil, !isClosing, loadingView.isHidden else {
            return
        }
        view.endEditing(true)
        loadingView.isHidden = false
        work = Task {
            do {
                let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
                try await SharedItemLoader.withInputs(from: items) { inputs in
                    if let session {
                        _ = try await session.enqueueSharedItems(
                            inputs,
                            conversationID: conversation.conversationID,
                            recipientID: conversation.user?.userID,
                        )
                        didEnqueue = true
                    } else if let pendingSession {
                        let share = try await pendingSession.stage(
                            inputs,
                            conversationID: conversation.conversationID,
                            recipientID: conversation.user?.userID,
                        )
                        if Task.isCancelled {
                            _ = share.withdraw()
                        } else {
                            stagedShare = share
                        }
                    } else {
                        throw CancellationError()
                    }
                }
                try Task.checkCancellation()
                if let stagedShare {
                    // Try the lock first, it may have been released while the user was picking a recipient.
                    var status = try await enqueueIfPossible(stagedShare)
                    if status == .staged {
                        status = await stagedShare.deliver()
                        try Task.checkCancellation()
                    }
                    if status == .staged || status == .accepted {
                        // No response, probably because the main app is suspended without the lock.
                        status = try await enqueueIfPossible(stagedShare)
                    }
                    switch status {
                    case .enqueued, .sent:
                        didEnqueue = true
                    case .staged, .accepted:
                        finish(.unavailable)
                        return
                    case .rejected:
                        finish(.cancelled)
                        return
                    }
                }
                if !fromIntent {
                    sendMessageIntent(conversation: conversation, avatarImage: avatarImage)
                }
                // Pending jobs survive the deadline and resume in the main app.
                _ = try await session?.drainOutgoingMessages(until: .now + .seconds(10))
                finish(.completed)
            } catch {
                switch stagedShare?.status {
                case .staged, .accepted:
                    finish(.unavailable)
                case .enqueued, .sent:
                    finish(.completed)
                case .rejected, nil:
                    finish(.cancelled)
                }
            }
        }
    }
    
    /// Enqueues the staged share here if no process holds the lock. Returns the latest status.
    private func enqueueIfPossible(_ share: StagedShare) async throws -> PendingShareStatus {
        guard let client else {
            throw CancellationError()
        }
        switch await client.openSession() {
        case .active(let session):
            try Task.checkCancellation()
            self.session = session
            observePreemption(of: session)
            try await session.enqueuePendingShares()
        case .lockBusy, .degraded:
            break
        }
        return share.status
    }
    
    private func sendMessageIntent(conversation: RecipientSearchItem, avatarImage: UIImage?) {
        let recipientHandle = INPersonHandle(value: conversation.conversationID, type: .unknown)
        let recipient = INPerson(
            personHandle: recipientHandle,
            nameComponents: nil,
            displayName: conversation.name,
            image: nil,
            contactIdentifier: nil,
            customIdentifier: conversation.conversationID,
        )
        let messageIntent = INSendMessageIntent(
            recipients: [recipient],
            outgoingMessageType: .unknown,
            content: nil,
            speakableGroupName: INSpeakableString(spokenPhrase: conversation.name),
            conversationIdentifier: conversation.conversationID,
            serviceName: nil,
            sender: nil,
            attachments: nil,
        )
        if let imageData = avatarImage?.pngData() {
            messageIntent.setImage(INImage(imageData: imageData), forParameterNamed: \.speakableGroupName)
        }
        
        let interaction = INInteraction(intent: messageIntent, response: nil)
        interaction.direction = .outgoing
        interaction.donate(completion: nil)
    }
    
}

extension ShareRecipientViewController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.recipient, for: indexPath)!
        if isSearching {
            cell.render(conversation: searchResults[indexPath.row])
        } else {
            cell.render(conversation: conversations[indexPath.section][indexPath.row])
        }
        return cell
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        return isSearching ? 1 : conversations.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return isSearching ? searchResults.count : conversations[section].count
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard !isSearching, !sectionTitles.isEmpty, !sectionIsEmpty(section) else {
            return nil
        }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: headerReuseID) as! RecipientHeaderView
        header.headerLabel.text = sectionTitles[section]
        return header
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if isSearching {
            return .leastNormalMagnitude
        } else if !sectionTitles.isEmpty {
            return sectionIsEmpty(section) ? .leastNormalMagnitude : 36
        } else {
            return .leastNormalMagnitude
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let conversation = isSearching ? searchResults[indexPath.row] : conversations[indexPath.section][indexPath.row]
        let cell = tableView.cellForRow(at: indexPath) as! RecipientCell
        shareAction(
            conversation: conversation,
            avatarImage: cell.avatarImageView.image,
            fromIntent: false,
        )
    }

    private func sectionIsEmpty(_ section: Int) -> Bool {
        return self.tableView(tableView, numberOfRowsInSection: section) == 0
    }
}
