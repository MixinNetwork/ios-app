import UIKit
import MixinClient

class RestoreFromCloudViewController: DeviceTransferSettingViewController {
    
    private let session: SignedInSession
    private let section = SettingsRadioSection(rows: [SettingsRow(title: R.string.localizable.restore_chat_history(), titleStyle: .highlighted)])
    
    private lazy var dataSource = SettingsDataSource(sections: [section])
    
    private var isQuerying = false
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.restore_from_icloud()
        tableHeaderView.imageView.image = R.image.setting.ic_restore_cloud()
        tableHeaderView.label.text = R.string.localizable.restore_chat_history_hint()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
}

extension RestoreFromCloudViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !isQuerying else {
            return
        }
        let client = session.client
        guard let container = try? AppGroupContainer.resolve(groupIdentifier: MixinClientConfiguration.appGroupIdentifier) else {
            restoreFromCloud()
            return
        }
        let databasePath = container.userDatabaseURL(identityNumber: client.identityNumber).path
        let databaseExists = FileManager.default.fileExists(atPath: databasePath)
        if databaseExists {
            isQuerying = true
            section.setAccessory(.busy, forRowAt: indexPath.row)
            Task { @MainActor [weak self] in
                let result: (String, Int)?
                var isInterrupted = false
                do {
                    result = try await client.userStore { store in
                        try await store.read { db in
                            guard let lastCreatedAt = try String.fetchOne(db, sql: "SELECT created_at FROM messages ORDER BY created_at DESC LIMIT 1") else {
                                return nil
                            }
                            let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM messages") ?? 0
                            return (lastCreatedAt, count)
                        }
                    }
                } catch {
                    // A broken database can still be replaced with the backup
                    result = nil
                    isInterrupted = MixinClientError.isLifecycleInterruption(error)
                    client.logs.general.error(category: "RestoreFromCloud", message: "Failed to load messages: \(error)")
                }
                guard let self else {
                    return
                }
                self.section.setAccessory(.none, forRowAt: indexPath.row)
                self.isQuerying = false
                guard !isInterrupted else {
                    // There may be messages to overwrite, let the user try again
                    return
                }
                if let (lastMessageCreatedAt, messageCount) = result {
                    let createdAt = DateFormatter.dateFull.string(fromRFC3339: lastMessageCreatedAt) ?? lastMessageCreatedAt
                    let title = R.string.localizable.restore_from_icloud_confirmation(messageCount, createdAt)
                    self.alert(title, actionTitle: R.string.localizable.overwrite()) { _ in
                        self.restoreFromCloud()
                    }
                } else {
                    self.restoreFromCloud()
                }
            }
        } else {
            restoreFromCloud()
        }
    }
    
}

extension RestoreFromCloudViewController {
    
    private func restoreFromCloud() {
        let controller = DeviceTransferProgressViewController(session: session, connection: .cloud)
        navigationController?.pushViewController(controller, animated: true)
    }
    
}
