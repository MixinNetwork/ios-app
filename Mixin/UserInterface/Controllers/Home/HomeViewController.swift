import UIKit
import MixinReporting
import StoreKit
import MixinClient

final class HomeViewController: UIViewController {
    
    static var showChangePhoneNumberTips = false
    
    @IBOutlet weak var circlesContainerView: UIView!
    @IBOutlet weak var tableView: UITableView!
    @IBOutlet weak var guideView: UIView!
    @IBOutlet weak var guideLabel: UILabel!
    @IBOutlet weak var guideButton: UIButton!
    
    private let connectingView = ActivityIndicatorView()
    private let titleButton = HomeTitleButton()
    
    private let dragDownThreshold: CGFloat = 80
    private let dragDownIndicator = DragDownIndicator()
    private let feedback = UISelectionFeedbackGenerator()
    private let messageCountPerPage = 30
    
    private var conversations = [ConversationItem]()
    private var needRefresh = true
    private var refreshing = false
    private var hasMoreConversations = false
    private var beginDraggingOffset: CGFloat = 0
    private var loadMoreMessageThreshold = 10
    private var isEditingRow = false
    private var observationTasks: [Task<Void, Never>] = []
    private var loadTask: Task<Void, Never>?
    private var iconTasks: [String: Task<Void, Never>] = [:]
    private var isConnected = false
    private var syncTotal = 0
    private var syncRemaining = 0

    private var topLeftTitle: String {
        session.client.userDefaults.user[.circleName] ?? R.string.localizable.mixin()
    }
    
    private let session: SignedInSession
    
    init?(session: SignedInSession, coder: NSCoder) {
        self.session = session
        super.init(coder: coder)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Use init(session:coder:)")
    }
    
    deinit {
        observationTasks.forEach { $0.cancel() }
        iconTasks.values.forEach { $0.cancel() }
        loadTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        title = R.string.localizable.chats()
        navigationItem.titleView = TransparentView()
        connectingView.hidesWhenStopped = true
        connectingView.tintColor = UIColor(displayP3RgbValue: 0xBCBEC3, alpha: 1)
        connectingView.snp.makeConstraints { make in
            make.width.height.equalTo(20)
        }
        titleButton.setTitle(topLeftTitle, for: .normal)
        titleButton.setTitleColor(R.color.text(), for: .normal)
        titleButton.titleLabel?.font = .systemFont(ofSize: 18, weight: .semibold)
        titleButton.addTarget(self, action: #selector(toggleCircles(_:)), for: .touchUpInside)
        let titleStackView = UIStackView(arrangedSubviews: [connectingView, titleButton])
        titleStackView.axis = .horizontal
        titleStackView.alignment = .center
        titleStackView.spacing = 10
        let titleItem = UIBarButtonItem(customView: titleStackView)
        if #available(iOS 26.0, *) {
            titleItem.hidesSharedBackground = true
        }
        navigationItem.leftBarButtonItem = titleItem
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem.tintedIcon(
                image: R.image.new_message(),
                target: self,
                action: #selector(newChat(_:)),
            ),
            UIBarButtonItem.tintedIcon(
                image: R.image.ic_app_category_scan(),
                target: self,
                action: #selector(scanQRCode),
            ),
            UIBarButtonItem.tintedIcon(
                image: R.image.ic_title_search(),
                target: self,
                action: #selector(showSearchAction),
            ),
        ]
        
        let client = session.client
        EventReporting.updateNotificationAuthorization()
        Task { [weak self] in
            do {
                let balance = try await client.tokens.totalUSDBalance()
                guard self != nil, !Task.isCancelled else {
                    return
                }
                EventReporting.updateAssetLevel(balance)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    ErrorReporting.report(error: error)
                }
            }
        }
        presentPopupTipIfNeeded()
        tableView.dataSource = self
        tableView.delegate = self
        tableView.separatorStyle = .singleLine
        tableView.tableFooterView = UIView()
        dragDownIndicator.bounds.size = CGSize(width: 40, height: 40)
        dragDownIndicator.center = CGPoint(x: tableView.frame.width / 2, y: -40)
        dragDownIndicator.isHidden = true
        tableView.addSubview(dragDownIndicator)
        observationTasks.append(Task { [weak self] in
            let events = await client.events()
            self?.isConnected = await client.connectionState == .connected
            self?.updateTitle()
            for await event in events {
                guard let self else {
                    return
                }
                switch event {
                case let .connectionStateChanged(state):
                    isConnected = state == .connected
                    syncTotal = 0
                    syncRemaining = 0
                    updateTitle()
                case let .syncProgress(remaining):
                    syncRemaining = remaining
                    syncTotal = remaining == 0 ? 0 : max(syncTotal, remaining)
                    updateTitle()
                case let .groupParticipantsChanged(id):
                    regenerateIcon(conversationID: id, force: true)
                case let .circleDeleted(id):
                    if id == client.userDefaults.user[.circleID] {
                        client.userDefaults.user[.circleID] = nil
                        client.userDefaults.user[.circleName] = nil
                        updateTitle()
                        dataDidChange()
                    }
                case let .circleUpdated(id):
                    if let circle = try? await client.circles.fetch(id: id), id == client.userDefaults.user[.circleID] {
                        client.userDefaults.user[.circleName] = circle.name
                        updateTitle()
                    }
                case .messageInserted, .messageRedecrypted, .messageStatusUpdated, .messagesDeleted,
                     .messagesExpired, .messageRecalled, .mentionsMarkedRead, .conversationMarkedRead, .conversationSynced,
                     .conversationStatusChanged, .conversationExpireInChanged, .usersUpdated,
                     .circleConversationsChanged, .messagesPinned, .messagesUnpinned:
                    dataDidChange()
                default:
                    break
                }
            }
        })
        observationTasks.append(Task { [weak self] in
            for await _ in await client.accountUpdates() {
                self?.reloadAccount()
            }
        })
        observationTasks.append(Task { [weak self] in
            for await event in await client.lifecycleEvents() {
                switch event {
                case .didResumeAccess:
                    self?.dataDidChange()
                default:
                    break
                }
            }
        })
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidBecomeActive(_:)), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(dismissSearch),
            name: dismissSearchNotification,
            object: nil,
        )
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        fetchConversations()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if HomeViewController.showChangePhoneNumberTips {
            HomeViewController.showChangePhoneNumberTips = false
            let alert = UIAlertController(title: R.string.localizable.setting_emergency_change_mobile(), message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: R.string.localizable.later(), style: .cancel, handler: nil))
            alert.addAction(UIAlertAction(title: R.string.localizable.change(), style: .default, handler: { (_) in
                let verify = VerifyMobileNumberPINValidationViewController(session: self.session, intent: .changeMobileNumber)
                self.navigationController?.pushViewController(verify, animated: true)
            }))
            present(alert, animated: true, completion: nil)
        }
        session.managedTasks.submit(RecoverRawTransactionTask())
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        dragDownIndicator.center.x = tableView.frame.width / 2
    }
    
    @IBAction func guideAction(_ sender: Any) {
        if let circleID = session.client.userDefaults.user[.circleID],
           let name = session.client.userDefaults.user[.circleName]
        {
            let editor = CircleEditorViewController.instance(
                session: session,
                name: name,
                circleID: circleID,
            ) { [weak self] in
                self?.setNeedsRefresh()
            }
            present(editor, animated: true, completion: nil)
        } else {
            let contacts = ContactsViewController(session: session, showAddContactButton: false)
            navigationController?.pushViewController(contacts, animated: true)
        }
    }
    
    @IBAction func toggleCircles(_ sender: Any) {
        let circles = CirclesViewController(session: session)
        circles.onChange = { [weak self] in
            self?.updateTitle()
            self?.setNeedsRefresh()
        }
        let navigation = GeneralAppearanceNavigationController(rootViewController: circles)
        present(navigation, animated: true)
    }
    
    @objc private func scanQRCode() {
        UIApplication.shared.homeNavigationController?.pushQRCodeScannerViewController()
    }
    
    @objc private func showSearchAction() {
        guard navigationController?.topViewController === self else {
            return
        }
        let storyboard = UIStoryboard(name: "Home", bundle: nil)
        let search = storyboard.instantiateViewController(identifier: "search") { coder in
            HomeAggregatedSearchViewController(session: self.session, coder: coder)
        }
        navigationController?.pushViewController(search, animated: true)
    }
    
    @objc private func newChat(_ sender: Any) {
        let newChat = NewChatViewController(session: session, actionNavigationController: navigationController)
        let navigationController = GeneralAppearanceNavigationController(rootViewController: newChat)
        present(navigationController, animated: true)
    }
    
    @objc private func applicationDidBecomeActive(_ sender: Notification) {
        presentPopupTipIfNeeded()
        fetchConversations()
    }
    
    @objc private func dataDidChange() {
        guard view.window != nil else {
            needRefresh = true
            return
        }
        fetchConversations()
    }
    
    @objc private func reloadAccount() {
        session.stickers.refreshStickersIfNeeded()
        Task {
            _ = try? await session.client.withMessaging { try await $0.processExpiredMessagesNow() }
        }
        DispatchQueue.main.async {
            self.presentPopupTipIfNeeded()
        }
    }
    
    private func updateTitle() {
        if !isConnected {
            connectingView.startAnimating()
            titleButton.setTitle(R.string.localizable.in_connecting(), for: .normal)
        } else if syncTotal > 0 {
            let progress = (syncTotal - syncRemaining) * 100 / syncTotal
            connectingView.startAnimating()
            titleButton.setTitle(R.string.localizable.syncing_progress(progress), for: .normal)
        } else {
            connectingView.stopAnimating()
            titleButton.setTitle(topLeftTitle, for: .normal)
        }
    }
    
    @objc func cancelSearching(_ sender: Any) {
        navigationController?.popToViewController(self, animated: true)
    }
    
    @objc func dismissSearch() {
        guard let navigationController,
              navigationController.viewControllers.contains(where: { $0 is HomeAggregatedSearchViewController })
        else {
            return
        }
        let viewControllers = navigationController.viewControllers.filter { !($0 is HomeSearchViewController) }
        navigationController.setViewControllers(viewControllers, animated: false)
    }
    
    func setNeedsRefresh() {
        needRefresh = true
        fetchConversations()
    }
    
}

extension HomeViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return conversations.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.conversation, for: indexPath)!
        cell.render(item: conversations[indexPath.row], currentUserID: session.client.userID)
        return cell
    }
    
}

extension HomeViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let conversation = conversations[indexPath.row]
        if conversation.status == ConversationStatus.start.rawValue {
            let id = conversation.conversationId
            Task { [client = session.client] in
                do {
                    try await client.withMessaging { try await $0.createPendingConversation(conversationID: id) }
                    dataDidChange()
                } catch {
                    if !MixinClientError.isLifecycleInterruption(error) {
                        showAutoHiddenHud(style: .error, text: error.localizedDescription)
                    }
                }
            }
        } else {
            conversation.unseenMessageCount = 0
            let vc = ConversationViewController.instance(session: session, conversation: conversation)
            navigationController?.pushViewController(vc, animated: true)
        }
    }
    
    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        return true
    }

    func tableView(_ tableView: UITableView, willBeginEditingRowAt indexPath: IndexPath) {
        isEditingRow = true
    }

    func tableView(_ tableView: UITableView, didEndEditingRowAt indexPath: IndexPath?) {
        isEditingRow = false
        fetchConversations()
    }
    
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let conversation = conversations[indexPath.row]
        let actions: [UIContextualAction]
        if conversation.pinTime == nil {
            actions = [deleteAction(forRowAt: indexPath), pinAction(forRowAt: indexPath)]
        } else {
            actions = [deleteAction(forRowAt: indexPath), unpinAction(forRowAt: indexPath)]
        }
        return UISwipeActionsConfiguration(actions: actions)
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard hasMoreConversations else {
            return
        }
        guard indexPath.row > conversations.count - loadMoreMessageThreshold else {
            return
        }
        guard !refreshing else {
            needRefresh = true
            return
        }

        fetchConversations()
    }
    
}

extension HomeViewController: UIScrollViewDelegate {
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        beginDraggingOffset = scrollView.contentOffset.y
        feedback.prepare()
    }
    
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let visibleTop = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let pullDistance = -visibleTop
        // Keep the entire indicator below the navigation bar, including during bounce-back.
        dragDownIndicator.isHidden = dragDownIndicator.frame.minY < visibleTop
        if pullDistance >= dragDownThreshold && !dragDownIndicator.isHighlighted {
            dragDownIndicator.isHighlighted = true
            feedback.selectionChanged()
        } else if pullDistance < dragDownThreshold && dragDownIndicator.isHighlighted {
            dragDownIndicator.isHighlighted = false
        }
    }
    
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        let pullDistance = -(scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
        if pullDistance >= dragDownThreshold {
            showSearchAction()
        }
    }
    
}

extension HomeViewController {

    private func fetchConversations() {
        guard !refreshing, !isEditingRow else {
            needRefresh = true
            return
        }
        refreshing = true
        needRefresh = false
        let client = session.client
        let circleID = client.userDefaults.user[.circleID]
        let limit = (tableView.indexPathsForVisibleRows?.last?.row ?? 0) + messageCountPerPage
        loadTask = Task { [weak self] in
            defer {
                self?.refreshing = false
                if self?.needRefresh == true, self?.isEditingRow == false, self?.view.window != nil {
                    self?.fetchConversations()
                }
            }
            do {
                let list = try await client.conversations.fetchList(circleID: circleID, limit: limit + 1)
                let items = list.items.prefix(limit)
                let icons = items.compactMap { item -> (String, String)? in
                    guard item.isGroup(), URL(string: item.iconUrl)?.scheme == nil else {
                        return nil
                    }
                    return (item.conversationId, item.iconUrl)
                }
                let missingIcons = await Task.detached(priority: .utility) { [directory = client.groupIconsURL] in
                    icons.compactMap { id, filename in
                        filename.isEmpty || !FileManager.default.fileExists(atPath: directory.appendingPathComponent(filename).path) ? id : nil
                    }
                }.value
                guard let self, !Task.isCancelled, !isEditingRow else {
                    return
                }
                guard circleID == client.userDefaults.user[.circleID] else {
                    needRefresh = true
                    return
                }
                for id in missingIcons {
                    regenerateIcon(conversationID: id, force: false)
                }
                hasMoreConversations = list.items.count > limit
                conversations = Array(items)
                tableView.reloadData()
                titleButton.showsTopRightDot = list.hasUnreadOutsideCircle
                updateGuideView()
                try await Task.sleep(for: .milliseconds(330))
            } catch {
                if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.warning(category: "Home", message: "Load conversations: \(error)")
                }
            }
        }
    }
    
    private func regenerateIcon(conversationID: String, force: Bool) {
        if !force, iconTasks[conversationID] != nil {
            return
        }
        iconTasks[conversationID]?.cancel()
        iconTasks[conversationID] = Task { [weak self, client = session.client] in
            defer {
                if !Task.isCancelled {
                    self?.iconTasks[conversationID] = nil
                }
            }
            do {
                guard let group = try await client.conversations.fetch(id: conversationID) else {
                    return
                }
                let previous = group.iconURL ?? ""
                guard URL(string: previous)?.scheme == nil else {
                    return
                }
                let directory = client.groupIconsURL
                if !force, !previous.isEmpty, FileManager.default.fileExists(atPath: directory.appendingPathComponent(previous).path) {
                    return
                }
                let participants = try await client.participants.fetchGroupIconParticipants(
                    GroupProfileViewController.IconParticipant.self,
                    conversationID: conversationID,
                )
                if participants.count < 4 {
                    let all = try await client.participants.fetch(conversationID: conversationID)
                    guard participants.count == all.count else {
                        return
                    }
                }
                try Task.checkCancellation()
                let filename = try await Task.detached(priority: .utility) { () throws -> String? in
                    guard let image = GroupIconMaker.make(participants: participants) else {
                        return nil
                    }
                    do {
                        return try GroupIconSaver.save(
                            image: image,
                            forGroupWith: conversationID,
                            participants: participants,
                            directory: directory,
                        )
                    } catch GroupIconSaver.Error.fileExists(let filename) {
                        return filename
                    }
                }.value
                try Task.checkCancellation()
                guard let filename else {
                    return
                }
                if try await client.conversations.updateGeneratedIcon(
                    conversationID: conversationID,
                    previousIcon: previous,
                    filename: filename,
                ) {
                    self?.dataDidChange()
                }
            } catch {
                if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.warning(category: "Home", message: "Generate group icon: \(error)")
                }
            }
        }
    }
    
    private func updateGuideView() {
        guard conversations.isEmpty else {
            guideView.isHidden = true
            return
        }
        if session.client.userDefaults.user[.circleID] == nil {
            guideLabel.text = R.string.localizable.chat_list_empty_info()
            guideButton.setTitle(R.string.localizable.start_messaging(), for: .normal)
        } else {
            guideLabel.text = R.string.localizable.circle_no_conversation_hint()
            guideButton.setTitle(R.string.localizable.add_conversations(), for: .normal)
        }
        guideView.isHidden = false
    }
    
    private func tableViewCommitPinAction(action: UIContextualAction, indexPath: IndexPath, completionHandler: (Bool) -> Void) {
        let conversation = conversations[indexPath.row]
        let destinationIndex: Int
        if conversation.pinTime == nil {
            let pinTime = Date().rfc3339String()
            conversation.pinTime = pinTime
            conversations.remove(at: indexPath.row)
            destinationIndex = 0
        } else {
            conversation.pinTime = nil
            conversations.remove(at: indexPath.row)
            destinationIndex = conversations.firstIndex(where: { $0.pinTime == nil && $0.createdAt < conversation.createdAt }) ?? conversations.count
        }
        let client = session.client
        let circleID = client.userDefaults.user[.circleID]
        let pinTime = conversation.pinTime
        Task {
            do {
                try await client.conversations.updatePinTime(
                    pinTime,
                    conversationID: conversation.conversationId,
                    circleID: circleID,
                )
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
            dataDidChange()
        }
        conversations.insert(conversation, at: destinationIndex)
        let destinationIndexPath = IndexPath(row: destinationIndex, section: 0)
        tableView.moveRow(at: indexPath, to: destinationIndexPath)
        if let cell = tableView.cellForRow(at: destinationIndexPath) as? ConversationCell {
            cell.render(item: conversation, currentUserID: session.client.userID)
        }
        completionHandler(true)
        tableView.setEditing(false, animated: true)
    }
    
    private func tableViewCommitDeleteAction(action: UIContextualAction, indexPath: IndexPath) {
        let conversation = conversations[indexPath.row]
        let alc = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)

        alc.addAction(UIAlertAction(title: R.string.localizable.clear_chat(), style: .destructive, handler: { [weak self](action) in
            self?.clearChatAction(conversation: conversation)
        }))

        if conversation.category == ConversationCategory.group.rawValue && conversation.status != ConversationStatus.quit.rawValue {
            alc.addAction(UIAlertAction(title: R.string.localizable.exit_group(), style: .destructive, handler: { [weak self](action) in
                self?.exitGroupAction(conversation: conversation)
            }))
        } else {
            alc.addAction(UIAlertAction(title: R.string.localizable.delete_chat(), style: .destructive, handler: { [weak self](action) in
                self?.deleteChatAction(conversation: conversation)
            }))
        }

        alc.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        self.present(alc, animated: true, completion: nil)
        tableView.setEditing(false, animated: true)
    }

    private func deleteChatAction(conversation: ConversationItem) {
        let conversationId = conversation.conversationId
        let alert: UIAlertController
        if conversation.category == ConversationCategory.group.rawValue {
            alert = UIAlertController(title: R.string.localizable.delete_group_chat_confirmation(conversation.name), message: nil, preferredStyle: .actionSheet)
        } else {
            alert = UIAlertController(title: R.string.localizable.delete_contact_chat_confirmation(conversation.ownerFullName), message: nil, preferredStyle: .actionSheet)
        }
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.delete_chat(), style: .destructive, handler: { (_) in
            Task { [client = self.session.client] in
                do {
                    try await client.withMessaging { try await $0.deleteChat(conversationID: conversationId) }
                    self.dataDidChange()
                } catch {
                    if !MixinClientError.isLifecycleInterruption(error) {
                        showAutoHiddenHud(style: .error, text: error.localizedDescription)
                    }
                }
            }
        }))
        present(alert, animated: true, completion: nil)
    }
    
    private func clearChatAction(conversation: ConversationItem) {
        let conversationId = conversation.conversationId
        let alert: UIAlertController
        if conversation.category == ConversationCategory.group.rawValue {
            alert = UIAlertController(title: R.string.localizable.clear_group_chat_confirmation(conversation.name), message: nil, preferredStyle: .actionSheet)
        } else {
            alert = UIAlertController(title: R.string.localizable.clear_contact_chat_confirmation(conversation.ownerFullName), message: nil, preferredStyle: .actionSheet)
        }
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.clear_chat(), style: .destructive, handler: { (_) in
            Task { [client = self.session.client] in
                do {
                    try await client.withMessaging { try await $0.clearChat(conversationID: conversationId) }
                    self.dataDidChange()
                } catch {
                    if !MixinClientError.isLifecycleInterruption(error) {
                        showAutoHiddenHud(style: .error, text: error.localizedDescription)
                    }
                }
            }
        }))
        present(alert, animated: true, completion: nil)
    }

    private func exitGroupAction(conversation: ConversationItem) {
        let conversationId = conversation.conversationId
        let alert = UIAlertController(title: R.string.localizable.exit_confirmation(conversation.name), message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.exit_group(), style: .destructive, handler: { (_) in
            let hud = Hud()
            hud.show(style: .busy, text: "")
            Task { [client = self.session.client] in
                do {
                    do {
                        try await client.http.exitConversation(id: conversationId)
                    } catch HTTPClient.HTTPClientError.response(let error) where error == .forbidden || error == .notFound {
                        // Already removed from this group.
                    }
                    try Task.checkCancellation()
                    try await client.withMessaging { try await $0.exitGroup(conversationID: conversationId) }
                    hud.hide()
                    self.dataDidChange()
                } catch {
                    hud.set(style: .error, text: error.localizedDescription)
                    hud.scheduleAutoHidden()
                }
            }
        }))
        present(alert, animated: true, completion: nil)
    }
    
    @objc private func presentPopupTipIfNeeded() {
        Task { [weak self] in
            guard let client = self?.session.client,
                  let tip = await PopupTip.inspect(client: client)
            else {
                return
            }
            await MainActor.run {
                guard
                    let self,
                    let tabBarController = UIApplication.shared.homeContainerViewController?.homeTabBarController,
                    let navigationController = self.navigationController,
                    tabBarController.selectedViewController == navigationController,
                    navigationController.topViewController == self,
                    self.presentedViewController == nil
                else {
                    return
                }
                switch tip {
                case .appRating:
                    if let scene = self.view.window?.windowScene,
                       scene.activationState == .foregroundActive
                    {
                        client.userDefaults.global[.appRatingRequestDate] = Date()
#if !DEBUG
                        if #available(iOS 16.0, *) {
                            AppStore.requestReview(in: scene)
                        } else {
                            SKStoreReviewController.requestReview(in: scene)
                        }
#endif
                    }
                default:
                    let controller = PopupTipViewController(session: self.session, tip: tip)
                    self.present(controller, animated: true)
                }
            }
        }
    }
    
    private func deleteAction(forRowAt indexPath: IndexPath) -> UIContextualAction {
        UIContextualAction(style: .destructive, title: R.string.localizable.delete()) { [weak self] (action, _, completionHandler: (Bool) -> Void) in
            self?.tableViewCommitDeleteAction(action: action, indexPath: indexPath)
            completionHandler(true)
        }
    }
    
    private func pinAction(forRowAt indexPath: IndexPath) -> UIContextualAction {
        let action = UIContextualAction(style: .destructive, title: R.string.localizable.pin_title()) { [weak self] (action, _, completionHandler: (Bool) -> Void) in
            self?.tableViewCommitPinAction(action: action, indexPath: indexPath, completionHandler: completionHandler)
        }
        action.backgroundColor = .theme
        return action
    }
    
    private func unpinAction(forRowAt indexPath: IndexPath) -> UIContextualAction {
        let action = UIContextualAction(style: .normal, title: R.string.localizable.unpin()) { [weak self] (action, _, completionHandler: (Bool) -> Void) in
            self?.tableViewCommitPinAction(action: action, indexPath: indexPath, completionHandler: completionHandler)
        }
        action.backgroundColor = .theme
        return action
    }
    
}
