import UIKit
import MixinClient

final class HomeAggregatedSearchViewController: UIViewController, HomeSearchViewController, SearchNavigationAnimating {
    
    @IBOutlet weak var tableView: UITableView!
    @IBOutlet weak var recentAppsContainerView: UIView!
    
    let searchBoxView = SearchBoxView()
    
    var searchTextField: UITextField! {
        searchBoxView.textField
    }
    
    private let resultLimit = 3
    
    private var searchTask: Task<Void, Never>?
    private var quickAccess: QuickAccessSearchResult?
    private var maoUser: MAONameSearchResult?
    private var assets = [AssetSearchResult]()
    private var users = [SearchResult]()
    private var conversationsByName = [SearchResult]()
    private var conversationsByMessage = [SearchResult]()
    private var lastKeyword: String?
    private var recentAppsViewController: RecentAppsViewController?
    
    private var maoNameSearchRequest: Task<Void, Never>?
    
    deinit {
        searchTask?.cancel()
        maoNameSearchRequest?.cancel()
    }
    
    let session: SignedInSession
    
    init?(session: SignedInSession, coder: NSCoder) {
        self.session = session
        super.init(coder: coder)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Use init(session:coder:)")
    }
    
    func openRecentApp(_ user: UserItem) {
        let conversation = ConversationViewController.instance(session: session, ownerUser: user)
        searchTextField.resignFirstResponder()
        homeNavigationController?.pushViewController(conversation, animated: true)
        conversation.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] _ in
            self?.homeViewController?.dismissSearch()
        }
    }
    
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        super.prepare(for: segue, sender: sender)
        if let vc = segue.destination as? RecentAppsViewController {
            vc.client = session.client
            recentAppsViewController = vc
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.standardAppearance = .backgroundColored
        navigationItem.scrollEdgeAppearance = .backgroundColored
        navigationItem.compactAppearance = .backgroundColored
        navigationItem.compactScrollEdgeAppearance = .backgroundColored
        navigationItem.hidesBackButton = true
        navigationItem.titleView = searchBoxView
        navigationItem.rightBarButtonItem = .cancelSearch(
            target: homeViewController,
            action: #selector(HomeViewController.cancelSearching(_:)),
        )
        searchTextField.delegate = self
        searchTextField.addTarget(
            self,
            action: #selector(searchAction(_:)),
            for: .editingChanged
        )
        tableView.register(SearchHeaderView.self,
                           forHeaderFooterViewReuseIdentifier: ReuseId.header)
        tableView.register(SearchFooterView.self,
                           forHeaderFooterViewReuseIdentifier: ReuseId.footer)
        tableView.register(R.nib.maoNameSearchResultCell)
        tableView.register(R.nib.peerCell)
        tableView.register(R.nib.assetCell)
        tableView.register(R.nib.quickAccessResultCell)
        let tableHeaderView = UIView()
        tableHeaderView.frame = CGRect(x: 0, y: 0, width: 0, height: CGFloat.leastNormalMagnitude)
        tableView.tableHeaderView = tableHeaderView
        tableView.dataSource = self
        tableView.delegate = self
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if trimmedKeyword == nil {
            showRecentApps()
        }
        if isMovingToParent {
            searchTextField.becomeFirstResponder()
        }
    }
    
    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil {
            cancelOperation()
            maoNameSearchRequest?.cancel()
            quickAccess?.cancelPreviousPerformRequest()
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
        [users, conversationsByName, conversationsByMessage]
            .flatMap({ $0 })
            .forEach({ $0.updateTitleAndDescription() })
        tableView.reloadData()
    }
    
    @IBAction func searchAction(_ sender: Any) {
        guard let keyword = trimmedKeyword else {
            cancelOperation()
            maoNameSearchRequest?.cancel()
            showRecentApps()
            lastKeyword = nil
            searchBoxView.isBusy = false
            return
        }
        guard keyword != lastKeyword else {
            searchBoxView.isBusy = false
            return
        }
        cancelOperation()
        quickAccess?.cancelPreviousPerformRequest()
        maoNameSearchRequest?.cancel()
        lastKeyword = nil
        let limit = self.resultLimit + 1 // Query 1 more object to see if there's more objects than the limit
        searchTask = Task { [weak self, client = session.client] in
            defer {
                if !Task.isCancelled {
                    self?.searchBoxView.isBusy = false
                }
            }
            do {
                try await Task.sleep(for: .milliseconds(500))
                let quickAccess = QuickAccessSearchResult(keyword: keyword)
                let assets = try await client.tokens.search(keyword: keyword, limit: limit)
                    .map { AssetSearchResult(asset: $0, keyword: keyword) }
                try Task.checkCancellation()
                switch quickAccess?.content {
                case .number:
                    break
                case .link, .none:
                    let name = keyword.hasSuffix(".mao") ? String(keyword.dropLast(4)) : keyword
                    if name.range(of: #"^[^\sA-Z]{1,128}$"#, options: .regularExpression) != nil,
                       let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
                        self?.maoNameSearchRequest = Task { [weak self] in
                            do {
                                let response = try await client.http.searchUser(keyword: encoded)
                                guard let self, !Task.isCancelled, trimmedKeyword == keyword else {
                                    return
                                }
                                maoUser = MAONameSearchResult(keyword: keyword, name: name, response: response)
                                UIView.performWithoutAnimation {
                                    self.tableView.reloadData()
                                }
                            } catch {
                                // A local search need not resolve to a MAO name.
                            }
                        }
                    }
                }
                let users = try await client.users.searchContacts(keyword: keyword, limit: limit)
                try Task.checkCancellation()
                let conversations = try await client.conversations.search(keyword: keyword, limit: limit)
                guard let self, !Task.isCancelled, trimmedKeyword == keyword else {
                    return
                }
                self.quickAccess = quickAccess
                if maoUser?.keyword != keyword {
                    maoUser = nil
                }
                self.assets = assets
                self.users = users.map { UserSearchResult(user: $0, keyword: keyword) }
                conversationsByName = conversations.map { ConversationSearchResult(conversation: $0, keyword: keyword) }
                conversationsByMessage = []
                tableView.reloadData()
                showSearchResults()
                let results = try await searchMessageConversations(keyword: keyword, limit: limit)
                try Task.checkCancellation()
                conversationsByMessage = results
                lastKeyword = keyword
                UIView.performWithoutAnimation {
                    self.tableView.reloadSections(Section.conversation.indexSet, with: .none)
                }
            } catch {
                if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.warning(category: "Search", message: "Search conversations: \(error)")
                }
            }
        }
        searchBoxView.isBusy = true
    }
    
}

extension HomeAggregatedSearchViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .quickAccess:
            quickAccess == nil ? 0 : 1
        case .maoUser:
            maoUser == nil ? 0 : 1
        case .asset:
            min(resultLimit, assets.count)
        case .user:
            min(resultLimit, users.count)
        case .group:
            min(resultLimit, conversationsByName.count)
        case .conversation:
            min(resultLimit, conversationsByMessage.count)
        }
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch Section(rawValue: indexPath.section)! {
        case .quickAccess:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.quick_access, for: indexPath)!
            cell.result = quickAccess
            return cell
        case .maoUser:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.mao_name_search_result, for: indexPath)!
            if let result = maoUser {
                cell.load(result: result)
            }
            return cell
        case .asset:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.asset, for: indexPath)!
            let result = assets[indexPath.row]
            cell.render(
                token: result.asset,
                attributedSymbol: result.attributedSymbol,
                currency: session.client.fiatCurrency,
            )
            return cell
        case .user:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.peer, for: indexPath)!
            cell.render(result: users[indexPath.row])
            return cell
        case .group:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.peer, for: indexPath)!
            cell.render(result: conversationsByName[indexPath.row])
            return cell
        case .conversation:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.peer, for: indexPath)!
            cell.render(result: conversationsByMessage[indexPath.row])
            return cell
        }
    }
    
    func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }
    
}

extension HomeAggregatedSearchViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        switch Section(rawValue: indexPath.section)! {
        case .quickAccess:
            UITableView.automaticDimension
        case .maoUser:
            MAONameSearchResultCell.height
        case .asset, .user, .group, .conversation:
            PeerCell.height
        }
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        let section = Section(rawValue: section)!
        switch section {
        case .quickAccess, .maoUser:
            return .leastNormalMagnitude
        case .asset, .user, .group, .conversation:
            if isEmptySection(section) {
                return .leastNormalMagnitude
            } else {
                return SearchHeaderView.height(isFirstSection: isFirstSection(section))
            }
        }
    }
    
    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        let section = Section(rawValue: section)!
        switch section {
        case .quickAccess, .maoUser:
            return .leastNormalMagnitude
        case .asset, .user, .group, .conversation:
            return isEmptySection(section) ? .leastNormalMagnitude : SearchFooterView.height
        }
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let section = Section(rawValue: section)!
        switch section {
        case .quickAccess, .maoUser:
            return nil
        case .asset, .user, .group, .conversation:
            if isEmptySection(section) {
                return nil
            } else {
                let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: ReuseId.header) as! SearchHeaderView
                view.isFirstSection = isFirstSection(section)
                view.label.text = section.title
                view.button.isHidden = models(forSection: section).count <= resultLimit
                view.section = section.rawValue
                view.delegate = self
                return view
            }
        }
    }
    
    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        let section = Section(rawValue: section)!
        switch section {
        case .quickAccess, .maoUser:
            return nil
        case .asset, .user, .group, .conversation:
            if isEmptySection(section) {
                return nil
            } else {
                return tableView.dequeueReusableHeaderFooterView(withIdentifier: ReuseId.footer)
            }
        }
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        searchTextField.resignFirstResponder()
        switch Section(rawValue: indexPath.section)! {
        case .quickAccess:
            quickAccess?.performQuickAccess(session: session) { [weak self] item in
                guard let item else {
                    return
                }
                guard let self else {
                    return
                }
                let profile = UserProfileViewController(session: session, user: item)
                present(profile, animated: true)
            }
        case .maoUser:
            if let maoUser, let app = maoUser.app {
                let web = MixinWebViewController(
                    session: session,
                    context: .init(conversationID: "", app: app, isAppVerified: maoUser.user.isVerified)
                )
                homeNavigationController?.pushViewController(web, animated: true)
            } else if let user = maoUser?.user, user.isCreatedByMessenger {
                let vc = ConversationViewController.instance(session: session, ownerUser: user)
                homeNavigationController?.pushViewController(vc, animated: true)
            }
        case .asset:
            let viewController = MixinTokenViewController(
                session: session,
                token: assets[indexPath.row].asset,
            )
            homeNavigationController?.pushViewController(viewController, animated: true)
        case .user:
            pushViewController(keyword: trimmedKeyword, result: users[indexPath.row])
        case .group:
            pushViewController(keyword: trimmedKeyword, result: conversationsByName[indexPath.row])
        case .conversation:
            pushViewController(keyword: trimmedKeyword, result: conversationsByMessage[indexPath.row])
        }
    }
    
}

extension HomeAggregatedSearchViewController: SearchHeaderViewDelegate {
    
    func searchHeaderViewDidSendMoreAction(_ view: SearchHeaderView) {
        guard let sectionValue = view.section, let section = Section(rawValue: sectionValue) else {
            return
        }
        searchTextField.resignFirstResponder()
        let category: SearchCategoryViewController.Category
        switch section {
        case .quickAccess, .maoUser:
            return
        case .asset:
            category = .asset
        case .user:
            category = .user
        case .group:
            category = .conversationsByName
        case .conversation:
            category = .conversationsByMessage
        }
        let searchCategory = SearchCategoryViewController(
            session: session,
            category: category,
            keyword: searchTextField.text
        )
        navigationController?.pushViewController(searchCategory, animated: true)
    }
    
}

extension HomeAggregatedSearchViewController {
    
    private enum ReuseId {
        static let header = "h"
        static let footer = "f"
    }
    
    private enum Section: Int, CaseIterable {
        
        case quickAccess = 0
        case maoUser
        case asset
        case user
        case group
        case conversation
        
        var title: String? {
            switch self {
            case .quickAccess, .maoUser:
                nil
            case .asset:
                R.string.localizable.assets()
            case .user:
                R.string.localizable.contact_title()
            case .group:
                R.string.localizable.conversations()
            case .conversation:
                R.string.localizable.messages()
            }
        }
        
        var indexSet: IndexSet {
            return IndexSet(integer: rawValue)
        }
        
    }
    
    private func cancelOperation() {
        searchTask?.cancel()
        quickAccess?.cancelPreviousPerformRequest()
    }
    
    private func showSearchResults() {
        tableView.isHidden = false
        recentAppsContainerView.isHidden = true
    }
    
    private func showRecentApps() {
        tableView.isHidden = true
        recentAppsViewController?.reloadIfNeeded()
        recentAppsContainerView.isHidden = false
    }
    
    private func models(forSection section: Section) -> [Any] {
        switch section {
        case .quickAccess, .maoUser:
            return []
        case .asset:
            return assets
        case .user:
            return users
        case .group:
            return conversationsByName
        case .conversation:
            return conversationsByMessage
        }
    }
    
    private func isEmptySection(_ section: Section) -> Bool {
        switch section {
        case .quickAccess:
            quickAccess == nil
        case .maoUser:
            maoUser == nil
        case .asset, .user, .group, .conversation:
            models(forSection: section).isEmpty
        }
    }
    
    private func isFirstSection(_ section: Section) -> Bool {
        return switch section {
        case .quickAccess:
            quickAccess != nil
        case .maoUser:
            quickAccess == nil && maoUser != nil
        case .asset:
            quickAccess == nil && maoUser == nil
        case .user:
            quickAccess == nil && maoUser == nil && assets.isEmpty
        case .group:
            quickAccess == nil && maoUser == nil && assets.isEmpty && users.isEmpty
        case .conversation:
            quickAccess == nil && maoUser == nil && assets.isEmpty && users.isEmpty && conversationsByName.isEmpty
        }
    }
    
}

extension HomeAggregatedSearchViewController: UITextFieldDelegate {
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }
    
}
