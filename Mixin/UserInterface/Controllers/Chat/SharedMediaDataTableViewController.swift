import MixinClient
import UIKit

class SharedMediaDataTableViewController: SharedMediaTableViewController {
    
    typealias ItemType = DataMessageViewModel
    
    override var conversationId: String! {
        didSet {
            dataSource.conversationId = conversationId
        }
    }
    
    private let messageFonts: MessageFontSet
    private lazy var dataSource = SharedMediaDataSource<ItemType, SharedMediaCategorizer<ItemType>>(client: client)
    
    private var previewDocumentController: UIDocumentInteractionController?
    private var previewDocumentMessageId: String?
    
    init(client: MixinClient, messageFonts: MessageFontSet) {
        self.messageFonts = messageFonts
        super.init(client: client)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(R.nib.sharedMediaDataCell)
        tableView.dataSource = self
        tableView.delegate = self
        dataSource.setDelegate(self)
        dataSource.reload()
    }
    
    private func preview(viewModel: DataMessageViewModel) {
        guard let mediaUrl = viewModel.message.mediaUrl else {
            return
        }
        guard let url = dataSource.client.attachments.fileURL(for: .files, filename: mediaUrl) else {
            return
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        previewDocumentController = UIDocumentInteractionController(url: url)
        previewDocumentController?.delegate = self
        if !(previewDocumentController?.presentPreview(animated: true) ?? false) {
            previewDocumentController?.presentOpenInMenu(from: CGRect.zero, in: self.view, animated: true)
        }
        previewDocumentMessageId = viewModel.messageId
    }
    
}

extension SharedMediaDataTableViewController: SharedMediaDataSourceDelegate {
    
    func sharedMediaDataSource(_ dataSource: AnyObject, itemsForConversationId conversationId: String, location: ItemType?, count: Int) async -> [ItemType] {
        let client = self.dataSource.client
        let anchorID = location?.messageId
        let messages = (try? await client.messages.fetchItems(
            conversationID: conversationId,
            anchorID: anchorID,
            older: true,
            limit: count,
            categories: ["SIGNAL_DATA", "PLAIN_DATA", "ENCRYPTED_DATA"],
        ))?.reversed() ?? []
        return messages.map { message in
            let model = DataMessageViewModel(message: message, fonts: messageFonts.current)
            model.client = client
            model.updateOperationButtonStyle()
            return model
        }
    }
    
    func sharedMediaDataSource(_ dataSource: AnyObject, itemForMessageId messageId: String) async -> ItemType? {
        let client = self.dataSource.client
        guard let msg = try? await client.messages.fetchItem(id: messageId) else {
            return nil
        }
        let model = DataMessageViewModel(message: msg, fonts: messageFonts.current)
        model.client = client
        model.updateOperationButtonStyle()
        return model
    }
    
    func sharedMediaDataSourceDidReload(_ dataSource: AnyObject) {
        tableView.reloadData()
        tableView.checkEmpty(dataCount: self.dataSource.numberOfSections,
                             text: R.string.localizable.no_files(),
                             photo: R.image.emptyIndicator.ic_data()!)
    }
    
    func sharedMediaDataSource(_ dataSource: AnyObject, didUpdateItemAt indexPath: IndexPath) {
        tableView.reloadRows(at: [indexPath], with: .automatic)
    }
    
    func sharedMediaDataSource(_ dataSource: AnyObject, didRemoveItemAt indexPath: IndexPath) {
        if self.dataSource.item(at: indexPath)?.messageId == previewDocumentMessageId {
            previewDocumentController?.dismissPreview(animated: true)
            previewDocumentController?.dismissMenu(animated: true)
            previewDocumentController = nil
            previewDocumentMessageId = nil
        }
        if self.dataSource.numberOfItems(in: indexPath.section) == 1 {
            tableView.deleteSections(IndexSet(integer: indexPath.section), with: .automatic)
        } else {
            tableView.deleteRows(at: [indexPath], with: .automatic)
        }
    }
    
}

extension SharedMediaDataTableViewController: UITableViewDataSource {
    
    func numberOfSections(in tableView: UITableView) -> Int {
        return dataSource.numberOfSections
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return dataSource.numberOfItems(in: section)
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.shared_media_data, for: indexPath)!
        if let item = dataSource.item(at: indexPath) {
            cell.render(viewModel: item)
        }
        return cell
    }
    
}

extension SharedMediaDataTableViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        dataSource.loadMoreEarlierItemsIfNeeded(location: indexPath)
        (cell as? AttachmentLoadingMessageCell)?.observeAttachment()
    }
    
    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        (cell as? AttachmentLoadingMessageCell)?.transferObservation = nil
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: headerReuseId) as! SharedMediaTableHeaderView
        view.label.text = dataSource.title(of: section)
        return view
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if let viewModel = dataSource.item(at: indexPath) {
            if let sceneDelegate = view.window?.windowScene?.delegate as? SceneDelegate {
                sceneDelegate.galleryWindow?.galleryViewController.pipController?.pauseAction(self)
            }
            preview(viewModel: viewModel)
        }
    }
    
}

extension SharedMediaDataTableViewController: UIDocumentInteractionControllerDelegate {
    
    func documentInteractionControllerViewControllerForPreview(_ controller: UIDocumentInteractionController) -> UIViewController {
        return self
    }
    
    func documentInteractionControllerDidEndPreview(_ controller: UIDocumentInteractionController) {
        previewDocumentController = nil
        previewDocumentMessageId = nil
    }
    
}
