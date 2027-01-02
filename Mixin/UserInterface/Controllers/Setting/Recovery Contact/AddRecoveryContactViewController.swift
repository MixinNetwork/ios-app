import UIKit

final class AddRecoveryContactViewController: SettingsTableViewController {
    
    private let session: SignedInSession
    
    private let dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [
            SettingsRow(title: R.string.localizable.enable_emergency_contact(), titleStyle: .highlighted, accessory: .disclosure)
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
        title = R.string.localizable.emergency_contact()
        navigationItem.rightBarButtonItem = .tintedIcon(
            image: R.image.ic_titlebar_help(),
            target: self,
            action: #selector(help(_:))
        )
        tableView.tableHeaderView = R.nib.recoveryContactTableHeaderView(withOwner: nil)
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
    @objc private func help(_ sender: Any) {
        UIApplication.shared.openURL(url: .recoveryContact)
    }
    
}

extension AddRecoveryContactViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let introduction = RecoveryContactIntroduction1ViewController(session: session)
        navigationController?.pushViewController(introduction, animated: true)
    }
    
}
