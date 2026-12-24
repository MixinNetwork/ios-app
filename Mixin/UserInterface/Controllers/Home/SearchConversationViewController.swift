import UIKit
import MixinClient

class SearchConversationViewController: UIViewController, HomeSearchViewController {
    
    @IBOutlet weak var searchBoxView: SearchBoxView!
    @IBOutlet weak var tableView: UITableView!
    
    let iconView = NavigationAvatarIconView()
    
    var conversationId = ""
    var conversation: ConversationItem?
    var inheritedKeyword: String?
    var lastKeyword: String?
    
    override var title: String? {
        didSet {
            titleLabel.text = title
        }
    }
    
    var searchTextField: UITextField! {
        return searchBoxView.textField
    }
    
    private var searchTask: Task<Void, Never>?
    private let titleLabel = UILabel()
    private let messageCountPerPage = 50
    private let loadMoreMessageThreshold = 5 // Distance to bottom
    private var conversationTask: Task<Void, Never>?
    
    private var user: UserItem?
    private var messages = [[MessageSearchResult]]()
    private var didLoadAllMessages = false
    
    let session: SignedInSession
    
    init(session: SignedInSession) {
        self.session = session
        let nib = R.nib.searchConversationView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        searchTask?.cancel()
        conversationTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        titleLabel.setFont(scaledFor: .systemFont(ofSize: 18, weight: .semibold), adjustForContentSize: true)
        titleLabel.textColor = R.color.text()!
        titleLabel.text = title
        navigationItem.titleView = titleLabel
        navigationItem.rightBarButtonItem = {
            let item = UIBarButtonItem(customView: iconView)
            item.width = 44
            if #available(iOS 26.0, *) {
                item.hidesSharedBackground = true
            }
            return item
        }()
        let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(profileAction))
        iconView.addGestureRecognizer(tapRecognizer)
        iconView.frame.size = iconView.intrinsicContentSize
        iconView.isUserInteractionEnabled = true
        iconView.hasShadow = true
        searchTextField.text = inheritedKeyword
        searchTextField.addTarget(self, action: #selector(searchAction(_:)), for: .editingChanged)
        searchTextField.delegate = self
        tableView.register(R.nib.peerCell)
        tableView.dataSource = self
        tableView.delegate = self
        if conversation == nil {
            let conversationId = self.conversationId
            conversationTask = Task { [weak self, client = session.client] in
                do {
                    let item = try await client.conversations.fetchItem(id: conversationId)
                    self?.conversation = item
                    if let id = item?.ownerId, !id.isEmpty {
                        self?.user = try await client.users.fetchItem(id: id)
                    }
                } catch {
                    if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                        showAutoHiddenHud(style: .error, text: error.localizedDescription)
                    }
                }
            }
        }
        if let keyword = inheritedKeyword {
            reloadMessages(keyword: keyword, before: nil)
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        searchTextField.resignFirstResponder()
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory else {
            return
        }
        messages.flatMap({ $0 })
            .forEach({ $0.updateTitleAndDescription() })
        tableView.reloadData()
    }
    
    func pushConversation(viewController: ConversationViewController) {
        homeNavigationController?.pushViewController(viewController, animated: true)
    }
    
    func load(searchResult: SearchResult) {
        conversationId = (searchResult as? MessagesWithinConversationSearchResult)?.conversationId ?? ""
        switch searchResult {
        case is MessagesWithGroupSearchResult:
            iconView.setGroupImage(with: searchResult.iconUrl)
        case let result as MessagesWithUserSearchResult:
            iconView.setImage(with: result.iconUrl, userId: result.userId, name: result.userFullname)
        default:
            break
        }
        title = searchResult.title?.string
    }
    
    @objc func searchAction(_ sender: Any) {
        searchTask?.cancel()
        searchTask = nil
        searchBoxView.isBusy = false
        guard let keyword = trimmedKeyword else {
            messages = []
            tableView.reloadData()
            lastKeyword = nil
            searchBoxView.isBusy = false
            return
        }
        guard keyword != lastKeyword else {
            return
        }
        reloadMessages(keyword: keyword, before: nil)
    }
    
    @objc func profileAction() {
        guard let user = user else {
            return
        }
        let vc = UserProfileViewController(session: session, user: user)
        present(vc, animated: true, completion: nil)
    }
    
    private func reloadMessages(keyword: String, before location: String?) {
        let limit = messageCountPerPage
        searchBoxView.isBusy = location == nil
        searchTask = Task { [weak self, client = session.client, conversationId] in
            defer {
                if !Task.isCancelled {
                    self?.searchTask = nil
                    self?.searchBoxView.isBusy = false
                }
            }
            do {
                let matches = try await client.userStore { store in
                    try await store.messages.search(
                        conversationID: conversationId,
                        keyword: keyword,
                        before: location,
                        limit: limit,
                    )
                }
                guard let self, !Task.isCancelled else {
                    return
                }
                let results = matches.map { match in
                    MessageSearchResult(
                        conversationId: conversationId,
                        messageId: match.messageID,
                        category: match.category,
                        content: match.content ?? "",
                        caption: match.caption,
                        createdAt: match.createdAt,
                        userId: match.userID ?? "",
                        fullname: match.fullName ?? "",
                        avatarUrl: match.avatarURL ?? "",
                        isVerified: match.isVerified,
                        identityNumber: match.identityNumber,
                        membership: match.membership,
                        keyword: keyword,
                    )
                }
                didLoadAllMessages = results.count < limit
                if location == nil {
                    messages = [results]
                    tableView.reloadData()
                    tableView.setContentOffset(.zero, animated: false)
                    lastKeyword = keyword
                } else if !results.isEmpty {
                    let section = IndexSet(integer: messages.count)
                    messages.append(results)
                    tableView.insertSections(section, with: .automatic)
                }
            } catch {
                if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
}

extension SearchConversationViewController: UITextFieldDelegate {
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }
    
}

extension SearchConversationViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return messages[section].count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.peer, for: indexPath)!
        cell.render(result: messages[indexPath.section][indexPath.row])
        return cell
    }
    
    func numberOfSections(in tableView: UITableView) -> Int {
        return messages.count
    }
    
}

extension SearchConversationViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard !didLoadAllMessages, searchTask == nil, indexPath.section == messages.count - 1 else {
            return
        }
        guard indexPath.row >= messageCountPerPage - loadMoreMessageThreshold else {
            return
        }
        guard let location = messages.last?.last?.messageId else {
            return
        }
        guard let keyword = trimmedKeyword else {
            return
        }
        reloadMessages(keyword: keyword, before: location)
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let conversation = conversation else {
            return
        }
        guard let keyword = trimmedKeyword else {
            return
        }
        let messageId = messages[indexPath.section][indexPath.row].messageId
        let highlight = ConversationDataSource.Highlight(keyword: keyword, messageId: messageId)
        let vc = ConversationViewController.instance(session: session, conversation: conversation, highlight: highlight)
        pushConversation(viewController: vc)
    }
    
}
