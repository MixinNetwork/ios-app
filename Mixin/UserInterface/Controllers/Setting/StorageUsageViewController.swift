import Foundation
import UIKit
import MixinClient

final class StorageUsageViewController: UIViewController {
    
    @IBOutlet weak var activityIndicatorView: ActivityIndicatorView!
    @IBOutlet weak var tableView: UITableView!
    
    @IBOutlet weak var activityIndicatorHeightConstraint: NSLayoutConstraint!
    
    static let didChangeNotification = Notification.Name("one.mixin.services.storageUsageDidChange")
    
    private let client: MixinClient
    private var conversations = [ConversationStorageUsage]()
    
    init(client: MixinClient) {
        self.client = client
        let nib = R.nib.storageUsageView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.storage_usage()
        tableView.register(R.nib.storageUsageCell)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.tableFooterView = UIView()
        fetchConversations()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(fetchConversations),
                                               name: Self.didChangeNotification,
                                               object: nil)
    }
    
    @objc private func fetchConversations() {
        let startTime = Date()
        Task {
            do {
                let conversations = try await client.storageUsageConversations()
                let remaining = 1.5 - Date().timeIntervalSince(startTime)
                if remaining > 0 {
                    try await Task.sleep(for: .seconds(remaining))
                }
                reload(conversations: conversations)
            } catch {
                activityIndicatorView.stopAnimating()
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
    private func reload(conversations: [ConversationStorageUsage]) {
        self.conversations = conversations
        tableView.reloadData()
        tableView.layoutIfNeeded()
        activityIndicatorHeightConstraint.constant = 0
        UIView.animate(withDuration: 0.3, animations: {
            self.view.layoutIfNeeded()
        }) { (_) in
            self.activityIndicatorView.stopAnimating()
        }
    }
    
}

extension StorageUsageViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return conversations.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.storage_usage, for: indexPath)!
        let conversation = conversations[indexPath.row]
        switch conversation.category.flatMap(ConversationCategory.init(rawValue:)) {
        case .contact:
            cell.avatarImageView.setImage(with: conversation.ownerAvatarURL ?? "",
                                          userId: conversation.ownerID ?? "",
                                          name: conversation.ownerFullName ?? "")
            cell.badgeImageView.image = UserBadgeIcon.smallImage(
                membership: conversation.ownerMembership,
                isVerified: conversation.ownerIsVerified ?? false,
                identityNumber: conversation.ownerIdentityNumber
            )
        case .group:
            cell.avatarImageView.setGroupImage(with: conversation.iconURL ?? "")
            cell.badgeImageView.image = R.image.group_indicator_small()
        case .none:
            break
        }
        cell.badgeImageView.isHidden = cell.badgeImageView.image == nil
        cell.nameLabel.text = conversation.getConversationName()
        cell.sizeLabel.text = VideoMessageViewModel.byteCountFormatter.string(fromByteCount: conversation.mediaSize ?? 0)
        return cell
    }
    
}

extension StorageUsageViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        navigationController?.pushViewController(ClearStorageViewController.instance(client: client, conversation: conversations[indexPath.row]), animated: true)
    }
    
}
