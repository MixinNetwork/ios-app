import UIKit

class ChatsViewController: SettingsTableViewController {
    
    private let session: SignedInSession
    
    private let dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [
            SettingsRow(title: R.string.localizable.backup_to_icloud(), accessory: .disclosure),
        ]),
        SettingsSection(footer: R.string.localizable.transfer_to_another_phone_hint(), rows: [
            SettingsRow(title: R.string.localizable.transfer_to_pc(), accessory: .disclosure),
            SettingsRow(title: R.string.localizable.transfer_to_another_phone(), accessory: .disclosure),
        ]),
        SettingsSection(footer: R.string.localizable.restore_from_pc_hint(), rows: [
            SettingsRow(title: R.string.localizable.restore_from_pc(), accessory: .disclosure),
        ]),
    ])
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.setting_chats()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
}

extension ChatsViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let vc: UIViewController
        switch indexPath.section {
        case 0:
            if FileManager.default.ubiquityIdentityToken == nil {
                alert(R.string.localizable.backup_disable_hint())
                return
            } else {
                vc = BackupViewController(session: session)
            }
        case 1:
            if indexPath.row == 0 {
                vc = TransferToDesktopViewController(session: session)
            } else {
                vc = TransferToPhoneViewController(session: session)
            }
        default:
            vc = RestoreFromDesktopViewController(session: session)
        }
        navigationController?.pushViewController(vc, animated: true)
    }
    
}
