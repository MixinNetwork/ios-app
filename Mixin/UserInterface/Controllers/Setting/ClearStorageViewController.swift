import UIKit
import MixinFoundation
import MixinClient

class ClearStorageViewController: UITableViewController {
    
    @IBOutlet weak var photoCell: ModernSelectedBackgroundCell!
    @IBOutlet weak var videoCell: ModernSelectedBackgroundCell!
    @IBOutlet weak var audioCell: ModernSelectedBackgroundCell!
    @IBOutlet weak var fileCell: ModernSelectedBackgroundCell!
    @IBOutlet weak var photoCheckmark: CheckmarkView!
    @IBOutlet weak var videoCheckmark: CheckmarkView!
    @IBOutlet weak var audioCheckmark: CheckmarkView!
    @IBOutlet weak var fileCheckmark: CheckmarkView!
    @IBOutlet weak var photosLabel: UILabel!
    @IBOutlet weak var videosLabel: UILabel!
    @IBOutlet weak var audiosLabel: UILabel!
    @IBOutlet weak var filesLabel: UILabel!

    private let client: MixinClient
    private let conversation: ConversationStorageUsage
    private var isClearPhotos = true
    private var isClearVideos = true
    private var isClearAudios = true
    private var isClearFiles = true
    private var categorys = [String: ConversationCategoryStorage]()

    init?(coder: NSCoder, client: MixinClient, conversation: ConversationStorageUsage) {
        self.client = client
        self.conversation = conversation
        super.init(coder: coder)
        title = conversation.getConversationName()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Use instance(client:conversation:)")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = .button(
            title: R.string.localizable.clear(),
            target: self,
            action: #selector(confirmClear(_:))
        )
        tableView.tableFooterView = UIView()
        let conversationId = conversation.conversationID
        Task { [weak self, client] in
            do {
                let categoryStorages = try await client.categoryStorageUsage(conversationID: conversationId)
                for categoryStorage in categoryStorages {
                    let mediaSize = categoryStorage.mediaSize
                    if categoryStorage.category.hasSuffix("_IMAGE") {
                        self?.categorys["_IMAGE"] = categoryStorage
                        self?.photosLabel.text = VideoMessageViewModel.byteCountFormatter.string(fromByteCount: mediaSize)
                    } else if categoryStorage.category.hasSuffix("_VIDEO") {
                        self?.categorys["_VIDEO"] = categoryStorage
                        self?.videosLabel.text = VideoMessageViewModel.byteCountFormatter.string(fromByteCount: mediaSize)
                    } else if categoryStorage.category.hasSuffix("_AUDIO") {
                        self?.categorys["_AUDIO"] = categoryStorage
                        self?.audiosLabel.text = VideoMessageViewModel.byteCountFormatter.string(fromByteCount: mediaSize)
                    } else if categoryStorage.category.hasSuffix("_DATA") {
                        self?.categorys["_DATA"] = categoryStorage
                        self?.filesLabel.text = VideoMessageViewModel.byteCountFormatter.string(fromByteCount: mediaSize)
                    }
                }

                self?.tableView.reloadData()
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
    class func instance(client: MixinClient, conversation: ConversationStorageUsage) -> ClearStorageViewController {
        R.storyboard.setting.clear_storage { coder in
            ClearStorageViewController(coder: coder, client: client, conversation: conversation)
        }
    }
    
    @objc private func confirmClear(_ button: UIBarButtonItem) {
        var messageCount = 0
        var size: Int64 = 0
        if isClearPhotos, let category = categorys["_IMAGE"] {
            messageCount += category.messageCount
            size += category.mediaSize
        }
        if isClearVideos, let category = categorys["_VIDEO"] {
            messageCount += category.messageCount
            size += category.mediaSize
        }
        if isClearAudios, let category = categorys["_AUDIO"] {
            messageCount += category.messageCount
            size += category.mediaSize
        }
        if isClearFiles, let category = categorys["_DATA"] {
            messageCount += category.messageCount
            size += category.mediaSize
        }
        let formatterSize = VideoMessageViewModel.byteCountFormatter.string(fromByteCount: size)
        let title: String
        if messageCount == 1 {
            title = R.string.localizable.setting_storage_clear(messageCount, formatterSize)
        } else {
            title = R.string.localizable.setting_storage_clear_count(messageCount, formatterSize)
        }
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.clear(), style: .destructive, handler: { [weak self](_) in
            self?.clearAction(button: button)
        }))
        if #available(iOS 26.0, *) {
            sheet.popoverPresentationController?.sourceItem = button
        } else {
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        }
        self.present(sheet, animated: true, completion: nil)
    }
    
    private func clearAction(button: UIBarButtonItem) {
        let clearPhotos = isClearPhotos && categorys["_IMAGE"]?.messageCount ?? 0 > 0
        let clearVideos = isClearVideos && categorys["_VIDEO"]?.messageCount ?? 0 > 0
        let clearAudios = isClearAudios && categorys["_AUDIO"]?.messageCount ?? 0 > 0
        let clearFiles = isClearFiles && categorys["_DATA"]?.messageCount ?? 0 > 0
        navigationItem.rightBarButtonItem = .busyIndicator()

        let conversationId = conversation.conversationID
        Task {
            var categories = [MessageCategory]()
            if clearPhotos {
                categories += AttachmentStorageDirectory.photos.messageCategories
            }
            if clearVideos {
                categories += AttachmentStorageDirectory.videos.messageCategories
            }
            if clearAudios {
                categories += AttachmentStorageDirectory.audios.messageCategories
            }
            if clearFiles {
                categories += AttachmentStorageDirectory.files.messageCategories
            }

            do {
                let ids = try await client.mediaMessageIDs(
                    conversationID: conversationId,
                    categories: categories.map(\.rawValue),
                )
                if !ids.isEmpty {
                    try await client.withMessaging { engine in
                        try await engine.deleteMessages(conversationID: conversationId, ids: ids)
                    }
                }
                NotificationCenter.default.post(name: StorageUsageViewController.didChangeNotification, object: self)
                navigationController?.popViewController(animated: true)
            } catch {
                navigationItem.rightBarButtonItem = button
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
}

extension ClearStorageViewController {

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch indexPath.row {
        case 0:
            photoCheckmark.status = isClearPhotos ? .selected : .deselected
            return photoCell
        case 1:
            videoCheckmark.status = isClearVideos ? .selected : .deselected
            return videoCell
        case 2:
            audioCheckmark.status = isClearAudios ? .selected : .deselected
            return audioCell
        case 3:
            fileCheckmark.status = isClearFiles ? .selected : .deselected
            return fileCell
        default:
            return UITableViewCell()
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch indexPath.row {
        case 0:
            isClearPhotos = !isClearPhotos
        case 1:
            isClearVideos = !isClearVideos
        case 2:
            isClearAudios = !isClearAudios
        case 3:
            isClearFiles = !isClearFiles
        default:
            break
        }
        tableView.reloadRows(at: [indexPath], with: .none)
        navigationItem.rightBarButtonItem?.isEnabled = isClearPhotos || isClearVideos || isClearAudios || isClearFiles
    }

}
