import UIKit
import MixinClient

final class GroupsInCommonViewController: UIViewController {
    
    private let tableView = UITableView(frame: .zero, style: .plain)
    
    private var groupsInCommon = [GroupInCommon]()
    private let session: SignedInSession
    private let userID: String
    
    init(session: SignedInSession, userID: String) {
        self.session = session
        self.userID = userID
        super.init(nibName: nil, bundle: nil)
        title = R.string.localizable.groups_in_common()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .background
        view.addSubview(tableView)
        tableView.snp.makeEdgesEqualToSuperview()
        tableView.delegate = self
        tableView.dataSource = self
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.register(R.nib.groupInCommonCell)
        Task { [weak self, client = session.client, userID] in
            do {
                let groups = try await client.conversations.fetchGroupsInCommon(
                    GroupInCommon.self,
                    accountID: client.userID,
                    userID: userID,
                )
                guard let self else {
                    return
                }
                groupsInCommon = groups
                tableView.reloadData()
                tableView.checkEmpty(
                    dataCount: groups.count,
                    text: R.string.localizable.no_results(),
                    photo: R.image.emptyIndicator.ic_search_result()!,
                )
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
}

extension GroupsInCommonViewController: UITableViewDataSource, UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        groupsInCommon.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.groups_in_common, for: indexPath)!
        cell.groupInCommon = groupsInCommon[indexPath.row]
        return cell
    }
    
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        80
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let id = groupsInCommon[indexPath.row].conversationId
        Task { [weak self, session] in
            guard let conversation = try? await session.client.conversations.fetchItem(id: id) else {
                return
            }
            let vc = ConversationViewController.instance(session: session, conversation: conversation)
            self?.navigationController?.pushViewController(vc, animated: true)
        }
    }
    
}
