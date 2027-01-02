import UIKit
import MixinClient

final class AddMemberViewController: PeerViewController<[UserItem], CheckmarkPeerCell, UserSearchResult> {
    
    private let session: SignedInSession
    private let conversationID: String?
    
    private var addMemberButton: UIBarButtonItem?
    private var alreadyInGroupUserIDs = Set<String>()
    private var selectedUserIDs = Set<String>()
    private var selectedUsers = [UserItem]() {
        didSet {
            updateSubtitle()
            addMemberButton?.isEnabled = !selectedUsers.isEmpty
        }
    }
    
    init(session: SignedInSession, appendingTo conversationID: String?) {
        self.session = session
        self.conversationID = conversationID
        super.init(client: session.client)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.titleView = NavigationTitleView(title: R.string.localizable.add_participants())
        let rightButtonTitle = if conversationID != nil {
            R.string.localizable.done()
        } else {
            R.string.localizable.next()
        }
        addMemberButton = .button(
            title: rightButtonTitle,
            target: self,
            action: #selector(addMember(_:)),
        )
        navigationItem.rightBarButtonItem = addMemberButton
        addMemberButton?.isEnabled = false
        searchBoxView.textField.placeholder = R.string.localizable.setting_auth_search_hint()
        tableView.allowsMultipleSelection = true
    }
    
    override func initData() {
        
        class ObjcAccessibleUser: NSObject {
            @objc let fullName: String
            let user: UserItem
            
            init(user: UserItem) {
                self.fullName = user.fullName
                self.user = user
                super.init()
            }
        }
        
        Task { [weak self, client, conversationID] in
            do {
                let (contacts, participantIDs) = try await client.readChat { chat in
                    let contacts = try chat.contacts(UserItem.self)
                    let ids = try conversationID.map { try chat.messengerParticipantIDs(conversationID: $0) } ?? []
                    return (contacts, ids)
                }
                guard let self else {
                    return
                }
                let (titles, sections) = UILocalizedIndexedCollation.current().catalog(
                    contacts.map(ObjcAccessibleUser.init),
                    usingSelector: #selector(getter: ObjcAccessibleUser.fullName),
                )
                sectionTitles = titles
                models = sections.map { $0.map(\.user) }
                alreadyInGroupUserIDs = participantIDs
                updateSubtitle()
                if let searchingKeyword {
                    search(keyword: searchingKeyword)
                } else {
                    tableView.reloadData()
                    textFieldEditingChanged(searchBoxView.textField)
                }
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
    override func search(keyword: String) {
        queue.cancelAllOperations()
        let op = BlockOperation()
        op.addExecutionBlock { [unowned op, weak self, models] in
            guard !op.isCancelled else {
                return
            }
            let results = models.joined()
                .filter { $0.matches(lowercasedKeyword: keyword) }
                .map { UserSearchResult(user: $0, keyword: keyword) }
            DispatchQueue.main.sync {
                guard let self, !op.isCancelled else {
                    return
                }
                self.searchingKeyword = keyword
                self.searchResults = [results]
                self.tableView.reloadData()
                self.reloadTableViewSelections()
            }
        }
        queue.addOperation(op)
    }
    
    override func stopSearching() {
        queue.cancelAllOperations()
        super.stopSearching()
    }
    
    override func reloadTableViewSelections() {
        super.reloadTableViewSelections()
        if isSearching {
            enumerateSearchResults { result, indexPath, _ in
                if selectedUserIDs.contains(result.user.userId) {
                    tableView.selectRow(at: indexPath, animated: false, scrollPosition: .none)
                }
            }
        } else {
            for (section, users) in models.enumerated() {
                for (row, user) in users.enumerated() where selectedUserIDs.contains(user.userId) {
                    let indexPath = IndexPath(row: row, section: section)
                    tableView.selectRow(at: indexPath, animated: false, scrollPosition: .none)
                }
            }
        }
    }
    
    override func configure(cell: CheckmarkPeerCell, at indexPath: IndexPath) {
        let user: UserItem
        if isSearching {
            let searchResult = searchResults[indexPath.section][indexPath.row]
            cell.render(result: searchResult)
            user = searchResult.user
        } else {
            user = models[indexPath.section][indexPath.row]
            cell.render(user: user)
        }
        cell.isForceSelected = alreadyInGroupUserIDs.contains(user.userId)
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return isSearching ? searchResults[section].count : models[section].count
    }
    
    override func numberOfSections(in tableView: UITableView) -> Int {
        return isSearching ? 1 : sectionTitles.count
    }
    
    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        let user = self.user(at: indexPath)
        if alreadyInGroupUserIDs.contains(user.userId) {
            return nil
        } else if selectedUserIDs.count + alreadyInGroupUserIDs.count == maxGroupMemberCount {
            showAutoHiddenHud(style: .error, text: R.string.localizable.group_participant_add_full())
            return nil
        } else if selectedUserIDs.count == 50 {
            showAutoHiddenHud(style: .error, text: R.string.localizable.group_participant_add_limit())
            return nil
        } else {
            return indexPath
        }
    }
    
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let user = self.user(at: indexPath)
        let inserted = selectedUserIDs.insert(user.userId).inserted
        if inserted {
            selectedUsers.append(user)
        }
    }
    
    override func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        let user = self.user(at: indexPath)
        guard let idx = selectedUsers.firstIndex(where: { $0.userId == user.userId }) else {
            return
        }
        selectedUsers.remove(at: idx)
        selectedUserIDs.remove(user.userId)
    }
    
    override func sectionIndexTitles(for tableView: UITableView) -> [String]? {
        isSearching ? nil : sectionTitles
    }
    
    private func updateSubtitle() {
        guard let titleView = navigationItem.titleView as? NavigationTitleView else {
            return
        }
        titleView.subtitle = "\(selectedUsers.count + alreadyInGroupUserIDs.count)/\(maxGroupMemberCount)"
    }
    
    private func user(at indexPath: IndexPath) -> UserItem {
        if isSearching {
            return searchResults[indexPath.section][indexPath.row].user
        } else {
            return models[indexPath.section][indexPath.row]
        }
    }
    
    @objc private func addMember(_ sender: UIBarButtonItem) {
        guard let conversationID else {
            let newGroup = NewGroupViewController(session: session, members: selectedUsers)
            navigationController?.pushViewController(newGroup, animated: true)
            return
        }
        let userIDs = selectedUsers.map(\.userId)
        navigationItem.rightBarButtonItem = .busyIndicator()
        Task { [weak self, client] in
            defer { self?.navigationItem.rightBarButtonItem = self?.addMemberButton }
            do {
                try await client.http.addGroupParticipants(
                    conversationID: conversationID,
                    userIDs: userIDs,
                )
                self?.navigationController?.popViewController(animated: true)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
}
