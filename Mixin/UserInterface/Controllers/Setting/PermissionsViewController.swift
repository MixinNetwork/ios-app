import UIKit
import WebKit
import MixinClient

final class PermissionsViewController: UIViewController {
    
    private let session: SignedInSession
    
    static let authorizationRevokedNotification = Notification.Name("one.mixin.messenger.PermissionsViewController.authorizationRevoked")
    static let appIdUserInfoKey = "aid"
    
    enum DataSource {
        case app(id: String)
        case response(AuthorizationResponse)
    }
    
    private let iconView = NavigationAvatarIconView()
    private let footerReuseId = "footer"
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    
    private let dataSource: DataSource
    
    private var isDataLoaded = false
    private var app: App?
    private var scopes = [AuthorizationScope]()
    private var dateDescription: String?
    
    init(session: SignedInSession, dataSource: DataSource) {
        self.dataSource = dataSource
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.permissions()
        let tapRecognizer = UITapGestureRecognizer(
            target: self,
            action: #selector(presentProfile(_:)),
        )
        iconView.addGestureRecognizer(tapRecognizer)
        iconView.isUserInteractionEnabled = true
        view.addSubview(tableView)
        tableView.snp.makeEdgesEqualToSuperview()
        tableView.separatorStyle = .none
        tableView.backgroundColor = .background
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(R.nib.permissionsTableViewCell)
        tableView.register(R.nib.permissionsActionCell)
        tableView.register(SettingsFooterView.self,
                           forHeaderFooterViewReuseIdentifier: footerReuseId)
        tableView.estimatedSectionFooterHeight = 10
        tableView.sectionFooterHeight = UITableView.automaticDimension
        
        switch dataSource {
        case .app(let id):
            let hud = Hud()
            hud.show(style: .busy, text: "")
            Task {
                do {
                    let responses = try await session.client.http.authorizations(appID: id)
                    if let response = responses.first {
                        self.reloadData(response: response)
                        hud.hide()
                    } else {
                        hud.set(style: .error, text: R.string.localizable.no_authorizations())
                        hud.scheduleAutoHidden()
                    }
                } catch {
                    hud.set(style: .error, text: error.localizedDescription)
                    hud.scheduleAutoHidden()
                }
            }
        case .response(let authorization):
            reloadData(response: authorization)
        }
    }
    
    @objc private func presentProfile(_ sender: Any) {
        guard let id = app?.appId else {
            return
        }
        Task {
            do {
                let user = try await session.client.localOrRemoteUser(id: id)
                present(UserProfileViewController(session: session, user: user), animated: true)
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    private func reloadData(response: AuthorizationResponse) {
        if navigationItem.rightBarButtonItem == nil {
            let item = UIBarButtonItem(customView: iconView)
            navigationItem.rightBarButtonItem = item
            iconView.snp.makeConstraints { make in
                make.size.equalTo(36)
            }
        }
        iconView.setImage(with: response.app.iconUrl,
                          userId: response.app.appId,
                          name: response.app.name)
        
        let createDate = DateFormatter.dateFull.string(fromRFC3339: response.createdAt) ?? ""
        let accessedDate = DateFormatter.dateFull.string(fromRFC3339: response.accessedAt) ?? ""
        
        app = response.app
        scopes = AuthorizationScopeDataSource(response: response).scopes
        dateDescription = R.string.localizable.setting_auth_access(createDate, accessedDate)
        isDataLoaded = true
        tableView.reloadData()
    }
    
    private func revoke() {
        guard let app = app else {
            return
        }
        let alert = UIAlertController(title: R.string.localizable.setting_revoke_confirmation(app.name), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.confirm(), style: .destructive, handler: { (action) in
            Task { [weak self, client = self.session.client] in
                do {
                    try await client.http.revokeAuthorization(appID: app.appId)
                    NotificationCenter.default.post(name: Self.authorizationRevokedNotification,
                                                    object: self,
                                                    userInfo: [Self.appIdUserInfoKey: app.appId])
                    if let appHost = URL(string: app.homeUri)?.host {
                        let dataStore = WKWebsiteDataStore.default()
                        let types = WKWebsiteDataStore.allWebsiteDataTypes()
                        dataStore.fetchDataRecords(ofTypes: types) { (records) in
                            dataStore.removeData(ofTypes: types,
                                                 for: records.filter { appHost.hasSuffix($0.displayName) },
                                                 completionHandler: {})
                        }
                    }
                    self?.navigationController?.popViewController(animated: true)
                } catch {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }))
        present(alert, animated: true, completion: nil)
    }
    
}

// MARK: - UITableViewDataSource
extension PermissionsViewController: UITableViewDataSource {
    
    func numberOfSections(in tableView: UITableView) -> Int {
        isDataLoaded ? 2 : 0
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard isDataLoaded else {
            return 0
        }
        if section == 0 {
            return scopes.count
        } else {
            return 1
        }
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch indexPath.section {
        case 0:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.permission, for: indexPath)!
            let scope = scopes[indexPath.row]
            cell.render(name: scope.title, desc: scope.description)
            return cell
        default:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.permissions_action, for: indexPath)!
            cell.contentLabel.text = R.string.localizable.revoke_access()
            cell.contentLabel.textColor = R.color.mixin_red()
            return cell
        }
    }
    
}

// MARK: - UITableViewDelegate
extension PermissionsViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.section == 0 {
            return 76
        } else {
            return 64
        }
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 0 ? 10 : .leastNormalMagnitude
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 1 {
            revoke()
        }
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        nil
    }
    
    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: footerReuseId) as! SettingsFooterView
        if section == 0, let text = dateDescription {
            view.text = text
        }
        return view
    }
    
}
