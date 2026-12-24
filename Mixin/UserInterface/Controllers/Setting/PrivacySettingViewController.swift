import UIKit
import MixinClient

final class PrivacySettingViewController: SettingsTableViewController {
    
    private let session: SignedInSession
    
    private let dataSource = SettingsDataSource(sections: [
        SettingsSection(footer: R.string.localizable.setting_privacy_tip(), rows: [
            SettingsRow(title: R.string.localizable.blocked_users(), accessory: .disclosure),
            SettingsRow(title: R.string.localizable.conversation(), accessory: .disclosure)
        ]),
        SettingsSection(rows: [
            SettingsRow(title: R.string.localizable.phone_number(), accessory: .disclosure),
            SettingsRow(title: R.string.localizable.phone_contacts(), accessory: .disclosure)
        ])
    ])
    
    private lazy var screenLockSection = SettingsSection(rows: [
        SettingsRow(title: R.string.localizable.screen_lock(), subtitle: screenLockTimeoutInterval, accessory: .disclosure)
    ])
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.privacy()
        if BiometryType.lockScreen != .none {
            dataSource.insertSection(screenLockSection, at: 2, animation: .none)
        }
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(updateScreenLockRow),
                                               name: ScreenLockSettingViewController.screenLockTimeoutDidUpdateNotification,
                                               object: nil)
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task {
            guard let blocked = try? await session.client.users.fetchBlockedUsers() else {
                return
            }
            let row = dataSource.row(at: IndexPath(row: 0, section: 0))
            let subtitle = switch blocked.count {
            case 0:
                R.string.localizable.none()
            case 1:
                R.string.localizable.contact_count(1)
            default:
                R.string.localizable.contact_count_count(blocked.count)
            }
            row.subtitle = .text(subtitle)
        }
    }
    
    @objc private func updateScreenLockRow() {
        let indexPath = IndexPath(row: 0, section: 2)
        let row = dataSource.row(at: indexPath)
        row.subtitle = .text(screenLockTimeoutInterval)
    }
    
    private var screenLockTimeoutInterval: String {
        if session.client.userDefaults.user[.lockScreenWithBiometricAuthentication] {
            let timeInterval = session.client.userDefaults.user[.lockScreenTimeoutInterval]
            return ScreenLockTimeFormatter.string(from: timeInterval)
        } else {
            return R.string.localizable.off();
        }
    }
    
}

extension PrivacySettingViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let client = session.client
        Task {
            let vc: UIViewController
            switch (indexPath.section, indexPath.row) {
            case (0, 0):
                vc = BlockedUsersViewController.instance(session: session)
            case (0, _):
                vc = ConversationSettingViewController(client: client, account: await client.account)
            case (1, 0):
                vc = PhoneNumberSettingViewController(client: client, account: await client.account)
            case (1, _):
                vc = PhoneContactsSettingViewController(client: client)
            default:
                vc = ScreenLockSettingViewController(client: client)
            }
            navigationController?.pushViewController(vc, animated: true)
        }
    }
    
}
