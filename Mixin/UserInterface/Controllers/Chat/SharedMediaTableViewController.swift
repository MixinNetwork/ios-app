import MixinClient
import UIKit

class SharedMediaTableViewController: UIViewController, SharedMediaContentViewController {
    
    let client: MixinClient
    let tableView = UITableView()
    let headerReuseId = "header"
    
    var conversationId: String!
    
    init(client: MixinClient) {
        self.client = client
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(tableView)
        tableView.backgroundColor = .clear
        tableView.snp.makeEdgesEqualToSuperview()
        tableView.register(SharedMediaTableHeaderView.self, forHeaderFooterViewReuseIdentifier: headerReuseId)
        tableView.rowHeight = 90
        tableView.sectionHeaderHeight = 40
        tableView.separatorStyle = .none
    }
    
}
