import UIKit
import MixinClient

final class EditFavoriteAppsViewController: PeerViewController<[User], FavoriteAppCell, ContactSearchResult> {
    
    private enum Section: Int, CaseIterable {
        case favorite = 0
        case candidate = 1
    }
    
    override class var tableViewStyle: UITableView.Style {
        .grouped
    }
    
    private let headerReuseID = "header"
    
    private var isUpdating = false
    
    private var hasData: Bool {
        if isSearching {
            !searchResults[Section.favorite.rawValue].isEmpty || !searchResults[Section.candidate.rawValue].isEmpty
        } else {
            !models[Section.favorite.rawValue].isEmpty || !models[Section.candidate.rawValue].isEmpty
        }
    }
    
    override func viewDidLoad() {
        models = [[User]](repeating: [], count: Section.allCases.count)
        searchResults = [[ContactSearchResult]](repeating: [], count: Section.allCases.count)
        super.viewDidLoad()
        title = R.string.localizable.my_favorite_bots()
        tableView.rowHeight = 70
        tableView.estimatedSectionHeaderHeight = 94
        tableView.register(EditFavoriteAppsHeaderView.self, forHeaderFooterViewReuseIdentifier: headerReuseID)
        tableView.allowsSelection = false
        searchBoxView.textField.placeholder = R.string.localizable.setting_auth_search_hint()
    }
    
    override func initData() {
        Task { [weak self, client] in
            do {
                let favorites = try await client.users.favoriteApps(userID: client.userID)
                let candidates = try await client.users.fetchAppFriends(excludingAppIDs: favorites.map(\.userID))
                guard let self else {
                    return
                }
                self.models = [favorites, candidates]
                if let keyword = self.searchingKeyword {
                    self.search(keyword: keyword)
                } else {
                    self.stopSearching()
                }
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    override func stopSearching() {
        queue.cancelAllOperations()
        super.stopSearching()
        tableView.checkEmpty(dataCount: models[Section.favorite.rawValue].count + models[Section.candidate.rawValue].count,
                             text: R.string.localizable.no_bots() + "\n" + R.string.localizable.profile_share_bot_hint(),
                             photo: R.image.emptyIndicator.ic_data()!)
    }
    
    override func search(keyword: String) {
        queue.operations
            .filter({ $0 != initDataOperation })
            .forEach({ $0.cancel() })
        let op = BlockOperation()
        let models = self.models
        op.addExecutionBlock { [unowned op, weak self] in
            guard self != nil, !op.isCancelled else {
                return
            }
            var allResultsCount: Int = 0
            let searchResults = models.map { users in
                users.compactMap { user in
                    if user.matches(lowercasedKeyword: keyword) {
                        allResultsCount += 1
                        return ContactSearchResult(user: user, keyword: keyword)
                    } else {
                        return nil
                    }
                }
            }
            DispatchQueue.main.sync {
                guard let self, !op.isCancelled else {
                    return
                }
                self.searchingKeyword = keyword
                self.searchResults = searchResults
                self.tableView.reloadData()
                self.tableView.checkEmpty(dataCount: allResultsCount,
                                          text: R.string.localizable.no_results(),
                                          photo: R.image.emptyIndicator.ic_search_result()!)
            }
        }
        queue.addOperation(op)
    }
    
    override func configure(cell: FavoriteAppCell, at indexPath: IndexPath) {
        if isSearching {
            cell.render(result: searchResults[indexPath.section][indexPath.row])
        } else {
            cell.render(user: models[indexPath.section][indexPath.row])
        }
        cell.isFavorite = Section(rawValue: indexPath.section) == .favorite
        cell.delegate = self
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        isSearching ? searchResults[section].count : models[section].count
    }
    
    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }
    
    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if Section(rawValue: section) == .candidate && hasData {
            UITableView.automaticDimension
        } else {
            .leastNormalMagnitude
        }
    }
    
    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard Section(rawValue: section) == .candidate && hasData else {
            return nil
        }
        let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: headerReuseID) as! EditFavoriteAppsHeaderView
        let numberOfFavorites = if isSearching {
            searchResults[Section.favorite.rawValue].count
        } else {
            models[Section.favorite.rawValue].count
        }
        if numberOfFavorites == 0 {
            view.descriptionWrapperViewTopConstraint.constant = 0
        } else {
            view.descriptionWrapperViewTopConstraint.constant = 20
        }
        return view
    }
    
}

extension EditFavoriteAppsViewController: FavoriteAppCellDelegate {
    
    func favoriteAppCellDidSelectAccessoryButton(_ cell: FavoriteAppCell) {
        guard let indexPath = tableView.indexPath(for: cell) else {
            return
        }
        let hud = Hud()
        let user = if isSearching {
            searchResults[indexPath.section][indexPath.row].user
        } else {
            models[indexPath.section][indexPath.row]
        }
        guard !isUpdating, let id = user.appID else {
            return
        }
        let remove = indexPath.section == Section.favorite.rawValue
        isUpdating = true
        hud.show(style: .busy, text: "")
        Task { [weak self, client] in
            defer {
                self?.isUpdating = false
            }
            do {
                let createdAt: String?
                if remove {
                    try await client.http.unfavoriteApp(id: id)
                    createdAt = nil
                } else {
                    createdAt = try await client.http.favoriteApp(id: id).createdAt ?? ""
                }
                try await client.users.updateFavoriteApp(
                    userID: client.userID,
                    appID: id,
                    createdAt: createdAt,
                )
                hud.hide()
                guard let self else {
                    return
                }
                self.models[indexPath.section].removeAll { $0.userID == user.userID }
                if remove {
                    self.models[Section.candidate.rawValue].insert(user, at: 0)
                } else {
                    self.models[Section.favorite.rawValue].append(user)
                }
                self.tableView.contentInset.top = self.models[Section.favorite.rawValue].isEmpty ? 20 : 10
                if let keyword = self.searchingKeyword {
                    self.search(keyword: keyword)
                } else {
                    self.tableView.reloadData()
                }
            } catch {
                hud.set(style: .error, text: error.localizedDescription)
                hud.scheduleAutoHidden()
            }
        }
    }
    
}
