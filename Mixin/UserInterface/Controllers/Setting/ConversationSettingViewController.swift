import UIKit
import MixinClient

class ConversationSettingViewController: SettingsTableViewController {
    
    private let client: MixinClient
    private var account: Account
    
    private let messageSourceSection = SettingsRadioSection(header: R.string.localizable.setting_conversation_tip(), rows: [
        SettingsRow(title: R.string.localizable.everybody(), accessory: .none),
        SettingsRow(title: R.string.localizable.my_contacts(), accessory: .none)
    ])
    private let conversationSourceSection = SettingsRadioSection(header: R.string.localizable.setting_conversation_group_tip(), rows: [
        SettingsRow(title: R.string.localizable.everybody(), accessory: .none),
        SettingsRow(title: R.string.localizable.my_contacts(), accessory: .none)
    ])
    
    private lazy var dataSource = SettingsDataSource(sections: [messageSourceSection, conversationSourceSection])
    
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
        title = R.string.localizable.conversation()
        switch account.receiveMessageSource {
        case ReceiveMessageSource.everybody.rawValue:
            messageSourceSection.setAccessory(.checkmark, forRowAt: 0)
        case ReceiveMessageSource.contacts.rawValue:
            messageSourceSection.setAccessory(.checkmark, forRowAt: 1)
        default:
            break
        }
        switch account.acceptConversationSource {
        case AcceptConversationSource.everybody.rawValue:
            conversationSourceSection.setAccessory(.checkmark, forRowAt: 0)
        case AcceptConversationSource.contacts.rawValue:
            conversationSourceSection.setAccessory(.checkmark, forRowAt: 1)
        default:
            break
        }
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
}

extension ConversationSettingViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let isMessage = indexPath.section == 0
        let section = isMessage ? messageSourceSection : conversationSourceSection
        let source = isMessage
            ? (indexPath.row == 0 ? ReceiveMessageSource.everybody : .contacts).rawValue
            : (indexPath.row == 0 ? AcceptConversationSource.everybody : .contacts).rawValue
        guard source != (isMessage ? account.receiveMessageSource : account.acceptConversationSource) else {
            return
        }
        tableView.isUserInteractionEnabled = false
        section.setAccessory(.busy, forRowAt: indexPath.row)
        Task {
            defer { tableView.isUserInteractionEnabled = true }
            do {
                let updated = try await client.http.updatePreference(
                    isMessage ? .receiveMessageSource(source) : .acceptConversationSource(source)
                )
                account = try await client.updateAccount(updated)
                section.setAccessory(.checkmark, forRowAt: indexPath.row)
            } catch {
                section.setAccessory(.checkmark, forRowAt: 1 - indexPath.row)
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
}
