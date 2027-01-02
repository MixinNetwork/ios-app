import UIKit
import MixinClient

class PhoneNumberSettingViewController: SettingsTableViewController {
    
    private let client: MixinClient
    private var account: Account
    
    private let section = SettingsRadioSection(header: R.string.localizable.phone_number_privacy(), rows: [
        SettingsRow(title: R.string.localizable.everybody()),
        SettingsRow(title: R.string.localizable.my_contacts()),
        SettingsRow(title: R.string.localizable.nobody())
    ])
    
    private lazy var dataSource = SettingsDataSource(sections: [section])
    
    private var currentSelectedRowIndex: Int {
        switch account.acceptSearchSource {
        case AcceptSearchSource.everybody.rawValue:
            return 0
        case AcceptSearchSource.contacts.rawValue:
            return 1
        case AcceptSearchSource.nobody.rawValue:
            return 2
        default:
            return 0
        }
    }
    
    init(client: MixinClient, account: Account) {
        self.client = client
        self.account = account
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.phone_number()
        section.setAccessory(.checkmark, forRowAt: currentSelectedRowIndex)
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
}

extension PhoneNumberSettingViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        
        let newSource: AcceptSearchSource
        switch indexPath.row {
        case 0:
            newSource = .everybody
        case 1:
            newSource = .contacts
        default:
            newSource = .nobody
        }
        
        guard newSource.rawValue != account.acceptSearchSource else {
            return
        }
        let indexBefore = self.currentSelectedRowIndex
        tableView.isUserInteractionEnabled = false
        section.setAccessory(.busy, forRowAt: indexPath.row)
        Task {
            defer { tableView.isUserInteractionEnabled = true }
            do {
                let updated = try await client.http.updatePreference(.acceptSearchSource(newSource.rawValue))
                account = try await client.updateAccount(updated)
                section.setAccessory(.checkmark, forRowAt: indexPath.row)
            } catch {
                section.setAccessory(.checkmark, forRowAt: indexBefore)
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
}
