import UIKit
import MixinClient

class DataAndStorageSettingsViewController: SettingsTableViewController {
    
    private let client: MixinClient
    
    private lazy var dataSource: SettingsDataSource = {
        let settings = client.userDefaults.user
        let photos = AppGroupUserDefaults.User.AutoDownload(
            rawValue: settings[.autoDownloadPhotosRawValue],
        ) ?? .wifiAndCellular
        let videos = AppGroupUserDefaults.User.AutoDownload(
            rawValue: settings[.autoDownloadVideosRawValue],
        ) ?? .never
        let files = AppGroupUserDefaults.User.AutoDownload(
            rawValue: settings[.autoDownloadFilesRawValue],
        ) ?? .never
        return SettingsDataSource(sections: [
            SettingsSection(footer: R.string.localizable.auto_download_hint(), rows: [
                SettingsRow(
                    title: R.string.localizable.photos(),
                    subtitle: photos.description,
                    accessory: .disclosure,
                ),
                SettingsRow(
                    title: R.string.localizable.videos(),
                    subtitle: videos.description,
                    accessory: .disclosure,
                ),
                SettingsRow(
                    title: R.string.localizable.files(),
                    subtitle: files.description,
                    accessory: .disclosure,
                ),
            ]),
            SettingsSection(rows: [
                SettingsRow(title: R.string.localizable.storage_usage(), accessory: .disclosure),
            ]),
        ])
    }()
    
    init(client: MixinClient) {
        self.client = client
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.data_and_storage_usage()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
}

extension DataAndStorageSettingsViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            
            func setAutoDownload(_ value: AppGroupUserDefaults.User.AutoDownload) {
                switch indexPath.row {
                case 0:
                    client.userDefaults.user[.autoDownloadPhotosRawValue] = value.rawValue
                case 1:
                    client.userDefaults.user[.autoDownloadVideosRawValue] = value.rawValue
                default:
                    client.userDefaults.user[.autoDownloadFilesRawValue] = value.rawValue
                }
                dataSource.row(at: indexPath).subtitle = .text(value.description)
            }
            
            let message = dataSource.row(at: indexPath).title
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .actionSheet)
            alert.addAction(UIAlertAction(title: R.string.localizable.never_auto_download(), style: .default, handler: { (_) in
                setAutoDownload(.never)
            }))
            alert.addAction(UIAlertAction(title: R.string.localizable.wifi(), style: .default, handler: { (_) in
                setAutoDownload(.wifi)
            }))
            alert.addAction(UIAlertAction(title: R.string.localizable.wifi_and_cellular(), style: .default, handler: { (_) in
                setAutoDownload(.wifiAndCellular)
            }))
            alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
            present(alert, animated: true, completion: nil)
        } else {
            let storageUsage = StorageUsageViewController(client: client)
            navigationController?.pushViewController(storageUsage, animated: true)
        }
    }
    
}

fileprivate extension AppGroupUserDefaults.User.AutoDownload {
    
    var description: String {
        switch self {
        case .never:
            return R.string.localizable.never_auto_download()
        case .wifi:
            return R.string.localizable.wifi()
        case .wifiAndCellular:
            return R.string.localizable.wifi_and_cellular()
        }
    }
    
}
