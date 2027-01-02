import UIKit
import MixinStorage
import MixinClient

class SharedMediaPostTableViewController: SharedMediaTableViewController {
    
    typealias ItemType = PostMessageViewModel
    
    override var conversationId: String! {
        didSet {
            dataSource.conversationId = conversationId
        }
    }
    
    private let session: SignedInSession
    private lazy var dataSource = SharedMediaDataSource<ItemType, SharedMediaCategorizer<ItemType>>(client: client)
    
    init(session: SignedInSession) {
        self.session = session
        super.init(client: session.client)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 100
        tableView.register(R.nib.sharedMediaPostCell)
        tableView.dataSource = self
        tableView.delegate = self
        dataSource.setDelegate(self)
        dataSource.reload()
    }
    
}

extension SharedMediaPostTableViewController: SharedMediaDataSourceDelegate {
    
    func sharedMediaDataSource(_ dataSource: AnyObject, itemsForConversationId conversationId: String, location: ItemType?, count: Int) async -> [ItemType] {
        let client = self.dataSource.client
        let anchorID = location?.messageId
        let messages = (try? await client.messages.fetchItems(
            conversationID: conversationId,
            anchorID: anchorID,
            older: true,
            limit: count,
            categories: ["SIGNAL_POST", "PLAIN_POST", "ENCRYPTED_POST"],
        ))?.reversed() ?? []
        let items = messages.map { message in
            let model = PostMessageViewModel(message: message, fonts: session.messageFonts.current)
            model.client = client
            return model
        }
        let layoutWidth = tableView.bounds.width
            - SharedMediaPostCell.backgroundHorizontalMargin * 2
            - SharedMediaPostCell.labelHorizontalMargin * 2
        for item in items {
            item.layout(width: layoutWidth, style: [])
        }
        return items
    }
    
    func sharedMediaDataSource(_ dataSource: AnyObject, itemForMessageId messageId: String) async -> ItemType? {
        let client = self.dataSource.client
        guard let msg = try? await client.messages.fetchItem(id: messageId) else {
            return nil
        }
        let model = PostMessageViewModel(message: msg, fonts: session.messageFonts.current)
        model.client = client
        return model
    }
    
    func sharedMediaDataSourceDidReload(_ dataSource: AnyObject) {
        tableView.reloadData()
        tableView.checkEmpty(dataCount: self.dataSource.numberOfSections,
                             text: R.string.localizable.no_posts(),
                             photo: R.image.emptyIndicator.ic_data()!)
    }
    
    func sharedMediaDataSource(_ dataSource: AnyObject, didUpdateItemAt indexPath: IndexPath) {
        tableView.reloadRows(at: [indexPath], with: .automatic)
    }
    
    func sharedMediaDataSource(_ dataSource: AnyObject, didRemoveItemAt indexPath: IndexPath) {
        if self.dataSource.numberOfItems(in: indexPath.section) == 1 {
            tableView.deleteSections(IndexSet(integer: indexPath.section), with: .automatic)
        } else {
            tableView.deleteRows(at: [indexPath], with: .automatic)
        }
    }
    
}

extension SharedMediaPostTableViewController: UITableViewDataSource {
    
    func numberOfSections(in tableView: UITableView) -> Int {
        dataSource.numberOfSections
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        dataSource.numberOfItems(in: section)
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.shared_media_post, for: indexPath)!
        if let item = dataSource.item(at: indexPath) {
            cell.render(viewModel: item)
        }
        return cell
    }
    
}

extension SharedMediaPostTableViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        dataSource.loadMoreEarlierItemsIfNeeded(location: indexPath)
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: headerReuseId) as! SharedMediaTableHeaderView
        view.label.text = dataSource.title(of: section)
        return view
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if let viewModel = dataSource.item(at: indexPath) {
            let message = Message(item: viewModel.message)
            let post = PostWebViewController(session: session, message: message)
            navigationController?.pushViewController(post, animated: true)
        }
    }
    
}
