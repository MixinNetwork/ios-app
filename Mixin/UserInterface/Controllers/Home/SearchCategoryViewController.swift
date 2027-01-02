import UIKit
import MixinClient
import SnapKit

final class SearchCategoryViewController: UIViewController, HomeSearchViewController {
    
    enum Category {
        
        case asset
        case user
        case conversationsByName
        case conversationsByMessage
        
        var title: String {
            switch self {
            case .asset:
                return R.string.localizable.assets()
            case .user:
                return R.string.localizable.contact_title()
            case .conversationsByName:
                return R.string.localizable.conversations()
            case .conversationsByMessage:
                return R.string.localizable.messages()
            }
        }
        
    }
    
    var searchTextField: UITextField! {
        searchBoxView.textField
    }
    
    private let category: Category
    private let inheritedKeyword: String?
    private let searchBoxView = SearchBoxView()
    
    private weak var tableView: UITableView!
    
    private var lastKeyword: String?
    private var models = [[Any]]()
    private var searchTask: Task<Void, Never>?
    
    let session: SignedInSession
    
    init(session: SignedInSession, category: Category, keyword: String?) {
        self.session = session
        self.category = category
        self.inheritedKeyword = keyword
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        searchTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.backgroundColor = R.color.background_secondary()
        
        let topView = UIView()
        topView.backgroundColor = R.color.background()
        view.addSubview(topView)
        topView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide)
            make.leading.trailing.equalToSuperview()
            make.height.equalTo(10)
        }
        
        let tableView = UITableView(frame: view.bounds, style: .plain)
        view.addSubview(tableView)
        tableView.snp.makeConstraints { make in
            make.top.equalTo(topView.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }
        self.tableView = tableView
        tableView.backgroundColor = R.color.background_secondary()
        tableView.alwaysBounceVertical = true
        tableView.keyboardDismissMode = .onDrag
        tableView.separatorStyle = .none
        tableView.rowHeight = 70
        
        navigationItem.standardAppearance = .backgroundColored
        navigationItem.scrollEdgeAppearance = .backgroundColored
        navigationItem.compactAppearance = .backgroundColored
        navigationItem.compactScrollEdgeAppearance = .backgroundColored
        navigationItem.title = ""
        navigationItem.titleView = searchBoxView
        navigationItem.rightBarButtonItem = .cancelSearch(
            target: homeViewController,
            action: #selector(HomeViewController.cancelSearching(_:))
        )
        searchTextField.addTarget(self, action: #selector(searchAction(_:)), for: .editingChanged)
        searchTextField.delegate = self
        searchTextField.text = inheritedKeyword
        switch category {
        case .asset:
            tableView.register(R.nib.assetCell)
        case .user, .conversationsByName, .conversationsByMessage:
            tableView.register(R.nib.peerCell)
        }
        let headerFrame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 36)
        let headerView = SearchHeaderView(frame: headerFrame)
        headerView.label.text = category.title
        headerView.button.isHidden = true
        headerView.isFirstSection = true
        tableView.tableHeaderView = headerView
        tableView.dataSource = self
        tableView.delegate = self
        searchAction(self)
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
        models.flatMap({ $0 })
            .compactMap({ $0 as? SearchResult })
            .forEach({ $0.updateTitleAndDescription() })
        tableView.reloadData()
    }
    
    @objc func searchAction(_ sender: Any) {
        searchTask?.cancel()
        guard let keyword = trimmedKeyword else {
            models = []
            tableView.reloadData()
            lastKeyword = nil
            searchBoxView.isBusy = false
            return
        }
        guard keyword != lastKeyword else {
            searchBoxView.isBusy = false
            return
        }
        let category = self.category
        searchBoxView.isBusy = true
        searchTask = Task { [weak self, client = session.client] in
            defer {
                if !Task.isCancelled {
                    self?.searchBoxView.isBusy = false
                }
            }
            do {
                try await Task.sleep(for: .milliseconds(200))
                let models: [Any]
                switch category {
                case .asset:
                    models = try await client.tokens.search(keyword: keyword, limit: nil)
                        .map { AssetSearchResult(asset: $0, keyword: keyword) }
                case .user:
                    models = try await client.users.searchContacts(keyword: keyword, limit: nil)
                        .map { UserSearchResult(user: $0, keyword: keyword) }
                case .conversationsByName:
                    models = try await client.conversations.search(keyword: keyword, limit: nil)
                        .map { ConversationSearchResult(conversation: $0, keyword: keyword) }
                case .conversationsByMessage:
                    guard let self else {
                        return
                    }
                    models = try await searchMessageConversations(keyword: keyword, limit: nil)
                }
                guard let self, !Task.isCancelled else {
                    return
                }
                self.models = [models]
                tableView.reloadData()
                lastKeyword = keyword
            } catch {
                if !Task.isCancelled, !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.warning(category: "Search", message: "Search category: \(error)")
                }
            }
        }
    }
    
}

extension SearchCategoryViewController: UITextFieldDelegate {
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }
    
}

extension SearchCategoryViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if models.isEmpty {
            return 0
        } else {
            return models[section].count
        }
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let model = models[indexPath.section][indexPath.row]
        switch category {
        case .asset:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.asset, for: indexPath)!
            let result = model as! AssetSearchResult
            cell.render(token: result.asset, attributedSymbol: nil, currency: session.client.fiatCurrency)
            return cell
        case .user, .conversationsByName, .conversationsByMessage:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.peer, for: indexPath)!
            let result = model as! SearchResult
            cell.render(result: result)
            return cell
        }
    }
    
    func numberOfSections(in tableView: UITableView) -> Int {
        return models.count
    }
    
}

extension SearchCategoryViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let model = models[indexPath.section][indexPath.row]
        switch category {
        case .asset:
            let assetID = (model as! AssetSearchResult).asset.assetID
            let session = self.session
            Task { @MainActor [weak self] in
                guard let token = try? await session.client.tokenItem(assetID: assetID),
                      let navigationController = self?.navigationController
                else {
                    return
                }
                let viewController = MixinTokenViewController(session: session, token: token)
                navigationController.pushViewController(viewController, animated: true)
            }
        case .user, .conversationsByName, .conversationsByMessage:
            pushViewController(keyword: trimmedKeyword, result: model as! SearchResult)
        }
    }
    
}
