import UIKit
import MixinClient

final class PhoneContactsSettingViewController: SettingsTableViewController {
    
    private let client: MixinClient
    private let dataSource = SettingsDataSource(sections: [])
    
    private lazy var hud = Hud()
    private lazy var uploadSection = SettingsSection(rows: [
        SettingsRow(title: R.string.localizable.upload_mobile_contacts(),
                    titleStyle: .highlighted)
    ])
    private lazy var deleteSection = SettingsSection(rows: [
        SettingsRow(title: R.string.localizable.delete_synced_contact(),
                    titleStyle: .destructive)
    ])
    
    init(client: MixinClient) {
        self.client = client
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Use init(client:)")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.phone_contacts()
        tableView.tableHeaderView = R.nib.phoneContactsSettingTableHeaderView(withOwner: nil)
        reloadData()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
    private func reloadData() {
        if client.userDefaults.user[.autoUploadsContacts] {
            dataSource.reloadSections([deleteSection])
        } else {
            dataSource.reloadSections([uploadSection])
        }
    }
    
    private func uploadContact(isUpload: Bool) {
        guard navigationController != nil else {
            return
        }
        let hud = self.hud
        hud.show(style: .busy, text: "")
        Task { [weak self, client] in
            do {
                // Posting an empty list explicitly deletes synced contacts.
                let contacts = isUpload ? try await PhoneContact.fetchAll() : []
                guard self != nil else {
                    hud.hide()
                    return
                }
                try await client.http.uploadContacts(contacts)
            } catch {
                hud.set(style: .error, text: error.localizedDescription)
                hud.scheduleAutoHidden()
                return
            }
            hud.hide()
            client.userDefaults.user[.autoUploadsContacts] = isUpload
            self?.reloadData()
            if isUpload {
                do {
                    let users = try await client.http.friends()
                    try await client.users.upsertProfiles(users)
                } catch {
                    MixinLogger.debug(category: "PhoneContacts", message: "\(error)")
                }
            }
        }
    }
    
}

extension PhoneContactsSettingViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if client.userDefaults.user[.autoUploadsContacts] {
            let alert = UIAlertController(title: R.string.localizable.setting_mobile_contact_warning(), message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
            alert.addAction(UIAlertAction(title: R.string.localizable.delete(), style: .default, handler: { (_) in
                self.uploadContact(isUpload: false)
            }))
            present(alert, animated: true, completion: nil)
        } else {
            uploadContact(isUpload: true)
        }
    }
    
}
