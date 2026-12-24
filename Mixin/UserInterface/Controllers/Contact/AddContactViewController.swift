import UIKit
import Contacts
import MixinClient

class AddContactViewController: SettingsTableViewController {

    private let session: SignedInSession
    
    private var client: MixinClient {
        session.client
    }
    
    private lazy var dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [
            SettingsRow(title: R.string.localizable.add_by_id_or_phone_number(), accessory: .disclosure),
            SettingsRow(title: R.string.localizable.add_by_phone_contacts(), accessory: .disclosure),
            SettingsRow(title: R.string.localizable.add_by_qr_code(), accessory: .disclosure),
        ])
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
        title = R.string.localizable.add_contact()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
}

extension AddContactViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch indexPath.row {
        case 0:
            let controller = AddPeopleViewController(session: session)
            navigationController?.pushViewController(controller, animated: true)
        case 1:
            if PhoneContact.hasAccess {
                let controller = PhoneContactViewController(client: client, initialContacts: nil)
                navigationController?.pushViewController(controller, animated: true)
            } else {
                requestPhoneContactAuthorization()
            }
        default:
            showMyQrCode()
        }
    }
    
}

extension AddContactViewController {
    
    private func showMyQrCode() {
        Task { [weak self, client] in
            let account = await client.account
            let qrCode = QRCodeViewController(account: account)
            self?.present(qrCode, animated: true)
        }
    }
    
    private func requestPhoneContactAuthorization() {
        let title: String
        let isNotDetermined = PhoneContact.authorizationStatus == .notDetermined
        if isNotDetermined {
            title = R.string.localizable.allow()
        } else {
            title = R.string.localizable.settings()
        }
        let window = AccessPhoneContactHintWindow(buttonTitle: title)
        window.action = { [weak self, client] in
            if isNotDetermined {
                Task { [weak self, client] in
                    let contacts: [PhoneContact]
                    do {
                        _ = try await CNContactStore().requestAccess(for: .contacts)
                        guard PhoneContact.hasAccess else {
                            return
                        }
                        client.userDefaults.user[.autoUploadsContacts] = true
                        contacts = try await PhoneContact.fetchAll()
                    } catch {
                        if self != nil, PhoneContact.hasAccess {
                            showAutoHiddenHud(style: .error, text: error.localizedDescription)
                        }
                        return
                    }
                    guard PhoneContact.hasAccess else {
                        return
                    }
                    Task.detached(priority: .utility) {
                        do {
                            try await client.http.uploadContacts(contacts)
                            let users = try await client.http.friends()
                            try await client.users.upsertProfiles(users)
                        } catch {
                            // Background contact sync is best-effort.
                        }
                    }
                    guard let self, self.navigationController?.topViewController === self else {
                        return
                    }
                    let controller = PhoneContactViewController(
                        client: client,
                        initialContacts: contacts,
                    )
                    self.navigationController?.pushViewController(controller, animated: true)
                }
            } else {
                UIApplication.shared.openAppSettings()
            }
        }
        present(window, animated: true)
    }
    
}
