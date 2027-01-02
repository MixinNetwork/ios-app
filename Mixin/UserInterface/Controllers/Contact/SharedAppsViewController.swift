import UIKit
import MixinClient

class SharedAppsViewController: UIViewController {
    
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var tableView: UITableView!
    
    private let session: SignedInSession
    
    var users = [User]() {
        didSet {
            tableView.reloadData()
        }
    }
    
    init(session: SignedInSession) {
        self.session = session
        let nib = R.nib.sharedAppsView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize.height = 340
        tableView.register(R.nib.sharedAppCell)
        tableView.dataSource = self
        tableView.delegate = self
    }
    
    @IBAction func dismissAction(_ sender: Any) {
        dismiss(animated: true, completion: nil)
    }
    
}

extension SharedAppsViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return users.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.shared_app, for: indexPath)!
        let user = users[indexPath.row]
        cell.infoView.render(user: user, description: .biography)
        return cell
    }
    
}

extension SharedAppsViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard let presenting = presentingViewController else {
            return
        }
        let user = users[indexPath.row]
        let item = UserItem.createUser(from: user)
        let session = self.session
        dismiss(animated: true) {
            let vc = UserProfileViewController(session: session, user: item)
            presenting.present(vc, animated: true, completion: nil)
        }
    }
    
}
