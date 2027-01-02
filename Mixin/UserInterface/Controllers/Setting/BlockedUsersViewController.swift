import UIKit
import MixinClient

class BlockedUsersViewController: UIViewController {
    
    @IBOutlet weak var tableView: UITableView!
    
    private let session: SignedInSession
    private let cellReuseId = "block"
    
    private var eventTask: Task<Void, Never>?
    private var users = [UserItem]()
    
    init?(coder: NSCoder, session: SignedInSession) {
        self.session = session
        super.init(coder: coder)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Use instance(session:)")
    }
    
    deinit {
        eventTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.blocked_users()
        tableView.tableFooterView = UIView()
        tableView.dataSource = self
        tableView.delegate = self
        eventTask = Task { [weak self, client = session.client] in
            for await event in await client.events() {
                switch event {
                case .usersUpdated:
                    await self?.fetchBlockedUsers()
                default:
                    break
                }
            }
        }
        Task {
            do {
                let users = try await session.client.http.blockingUsers()
                try Task.checkCancellation()
                try await session.client.users.upsertProfiles(users)
                await fetchBlockedUsers()
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task { await fetchBlockedUsers() }
    }
    
    class func instance(session: SignedInSession) -> BlockedUsersViewController {
        R.storyboard.setting.block { coder in
            BlockedUsersViewController(coder: coder, session: session)
        }
    }
    
    private func fetchBlockedUsers() async {
        guard let users = try? await session.client.users.fetchBlockedUsers() else {
            return
        }
        self.users = users
        tableView.reloadData()
        tableView.checkEmpty(
            dataCount: users.count,
            text: R.string.localizable.no_blocked_users(),
            photo: R.image.emptyIndicator.ic_blocked_users()!,
        )
    }
    
}

extension BlockedUsersViewController: UITableViewDelegate, UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return users.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: cellReuseId) as! BlockUserCell
        cell.infoView.render(user: users[indexPath.row])
        return cell
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let vc = UserProfileViewController(session: session, user: users[indexPath.row])
        present(vc, animated: true)
    }
    
}
