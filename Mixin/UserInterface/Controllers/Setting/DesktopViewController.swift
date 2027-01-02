import UIKit
import MixinClient

class DesktopViewController: SettingsTableViewController {
    
    private let session: SignedInSession
    private var eventTask: Task<Void, Never>?
    
    private let dataSource = SettingsDataSource(sections: [])
    
    private lazy var loginSection = SettingsSection(rows: [
        SettingsRow(title: R.string.localizable.scan_qr_code(),
                    accessory: .disclosure)
    ])
    private lazy var logoutSection = SettingsSection(footer: R.string.localizable.desktop_on_hint(), rows: [
        SettingsRow(title: R.string.localizable.log_out_from_desktop(), titleStyle: .highlighted)
    ])
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        eventTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.mixin_messenger_desktop()
        tableView.tableHeaderView = R.nib.desktopTableHeaderView(withOwner: nil)
        reloadData()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        eventTask = Task { [weak self, client = session.client] in
            let events = await client.events()
            self?.reloadData()
            for await event in events {
                if case .extensionSessionChanged = event {
                    self?.reloadData()
                }
            }
        }
    }
    
    @objc func reloadData() {
        if session.client.userDefaults.account[.extensionSession]?.isEmpty == false {
            dataSource.reloadSections([logoutSection])
        } else {
            if let lastLoginDate = session.client.userDefaults.account[.lastDesktopLoginDate] {
                let time = formattedString(from: lastLoginDate)
                loginSection.footer = R.string.localizable.last_active_time(time)
            } else {
                loginSection.footer = nil
            }
            dataSource.reloadSections([loginSection])
        }
    }
    
    private func formattedString(from date: Date) -> String {
        let secondsPerWeek: TimeInterval = 7 * 24 * 60 * 60
        let formatter: DateFormatter
        if date.timeIntervalSinceNow < secondsPerWeek {
            formatter = DateFormatter.nameOfTheDayAndTime
        } else {
            formatter = DateFormatter.dateAndTime
        }
        return formatter.string(from: date)
    }
    
}

extension DesktopViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if let sessionID = session.client.userDefaults.account[.extensionSession] {
            let desktopSession = DesktopSessionValidationViewController(session: session, intent: .logout(sessionID: sessionID))
            let authentication = AuthenticationViewController(session: session, intent: desktopSession)
            present(authentication, animated: true)
        } else {
            UIApplication.shared.homeNavigationController?.pushQRCodeScannerViewController()
        }
    }
    
}
