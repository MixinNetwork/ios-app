import UIKit

final class AccountSettingViewController: SettingsTableViewController, LogoutHandler {
    
    private let dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [
            SettingsRow(title: R.string.localizable.privacy(), accessory: .disclosure),
            SettingsRow(title: R.string.localizable.security(), accessory: .disclosure),
        ]),
        SettingsSection(rows: [
            SettingsRow(title: R.string.localizable.log_out(), titleStyle: .destructive, accessory: .disclosure),
            SettingsRow(title: R.string.localizable.delete_my_account(), titleStyle: .destructive, accessory: .disclosure),
        ])
    ])
    
    private let session: SignedInSession
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.account()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
}

extension AccountSettingViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let viewController: UIViewController
        switch indexPath.section {
        case 0:
            switch indexPath.row {
            case 0:
                viewController = PrivacySettingViewController(session: session)
            default:
                viewController = SecuritySettingViewController(session: session)
            }
        default:
            switch indexPath.row {
            case 0:
                presentLogoutConfirmationAlert(session: session)
                return
            default:
                viewController = DeleteAccountSettingViewController(session: session)
            }
        }
        navigationController?.pushViewController(viewController, animated: true)
    }
    
}
