import UIKit
import MixinClient

final class ScreenLockSettingViewController: SettingsTableViewController {
    
    private let client: MixinClient
    
    static let screenLockTimeoutDidUpdateNotification = Notification.Name("one.mixin.messenger.setting.ScreenLockSettingViewController.screenLockTimeoutDidUpdate")
    
    private let timeoutIntervals: [Double] = [60 * 0, 60 * 1, 60 * 5, 60 * 15, 60 * 60]
    
    private let dataSource = SettingsDataSource(sections: [])
    
    private lazy var biometricSwitchRow = SettingsRow(title: R.string.localizable.lock_with_biometric(BiometryType.lockScreen.localizedName),
                                                      accessory: .switch(isOn: client.userDefaults.user[.lockScreenWithBiometricAuthentication]))
    
    private lazy var timeoutIntervalRow = SettingsRow(title: R.string.localizable.auto_lock(),
                                                      subtitle: ScreenLockTimeFormatter.string(from: client.userDefaults.user[.lockScreenTimeoutInterval]),
                                                      accessory: .disclosure)
    
    init(client: MixinClient) {
        self.client = client
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.screen_lock()
        var rows = [biometricSwitchRow]
        if client.userDefaults.user[.lockScreenWithBiometricAuthentication] {
            rows.append(timeoutIntervalRow)
        }
        let biometricFooter =  R.string.localizable.screen_lock_enable_biometric_hint(BiometryType.lockScreen.localizedName)
        let section = SettingsSection(footer: biometricFooter, rows: rows)
        dataSource.insertSection(section, at: 0, animation: .none)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(biometricScreenLockDidChange(_:)),
                                               name: SettingsRow.accessoryDidChangeNotification,
                                               object: biometricSwitchRow)
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
}

extension ScreenLockSettingViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 && indexPath.row == 1 {
            let alert = UIAlertController(title: nil, message: R.string.localizable.auto_lock(), preferredStyle: .actionSheet)
            for interval in timeoutIntervals {
                alert.addAction(UIAlertAction(title: ScreenLockTimeFormatter.string(from: interval), style: .default, handler: { (_) in
                    self.setNewTimeoutInterval(interval)
                }))
            }
            alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
            present(alert, animated: true, completion: nil)
        }
    }
    
}

extension ScreenLockSettingViewController {
    
    @objc private func biometricScreenLockDidChange(_ notification: Notification) {
        client.userDefaults.user.modify(.lockScreenWithBiometricAuthentication) { $0.toggle() }
        let needsInsertIntervalRow = client.userDefaults.user[.lockScreenWithBiometricAuthentication]
            && dataSource.sections[0].rows.count == 1
        let needsRemoveIntervalRow = !client.userDefaults.user[.lockScreenWithBiometricAuthentication]
            && dataSource.sections[0].rows.count == 2
        if needsInsertIntervalRow {
            dataSource.appendRows([timeoutIntervalRow], into: 0, animation: .automatic)
            client.userDefaults.user[.lastLockScreenBiometricVerifiedDate] = Date()
        } else if needsRemoveIntervalRow {
            let indexPath = IndexPath(row: 1, section: 0)
            dataSource.deleteRow(at: indexPath, animation: .automatic)
        }
        NotificationCenter.default.post(name: Self.screenLockTimeoutDidUpdateNotification, object: nil)
    }
    
    private func setNewTimeoutInterval(_ interval: Double) {
        client.userDefaults.user[.lastLockScreenBiometricVerifiedDate] = Date()
        client.userDefaults.user[.lockScreenTimeoutInterval] = interval
        let subtitle = ScreenLockTimeFormatter.string(from: client.userDefaults.user[.lockScreenTimeoutInterval])
        timeoutIntervalRow.subtitle = .text(subtitle)
        NotificationCenter.default.post(name: Self.screenLockTimeoutDidUpdateNotification, object: nil)
    }
    
}

