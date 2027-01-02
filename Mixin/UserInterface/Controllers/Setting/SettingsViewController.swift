import UIKit
import MixinClient

final class SettingsViewController: SettingsTableViewController {
    
    private let dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [
            SettingsRow(icon: R.image.setting.ic_category_account(),
                        title: R.string.localizable.account(),
                        accessory: .disclosure),
            SettingsRow(icon: R.image.setting.ic_category_chats(),
                        title: R.string.localizable.setting_chats(),
                        accessory: .disclosure),
            SettingsRow(icon: R.image.setting.ic_category_notification(),
                        title: R.string.localizable.notification_and_confirmation(),
                        accessory: .disclosure),
            SettingsRow(icon: R.image.setting.ic_category_storage(),
                        title: R.string.localizable.data_and_storage_usage(),
                        accessory: .disclosure)
        ]),
        SettingsSection(rows: [
            SettingsRow(icon: R.image.setting.category_membership(),
                        title: R.string.localizable.mixin_one(),
                        accessory: .disclosure)
        ]),
        SettingsSection(rows: [
            SettingsRow(icon: R.image.setting.ic_category_appearance(),
                        title: R.string.localizable.appearance(),
                        accessory: .disclosure)
        ]),
        SettingsSection(rows: [
            SettingsRow(icon: R.image.setting.ic_category_desktop(),
                        title: R.string.localizable.mixin_messenger_desktop(),
                        accessory: .disclosure)
        ]),
        SettingsSection(rows: [
            SettingsRow(icon: R.image.setting.ic_category_feedback(),
                        title: R.string.localizable.feedback(),
                        accessory: .disclosure),
            SettingsRow(icon: R.image.setting.ic_category_share(),
                        title: R.string.localizable.invite_a_friend(),
                        accessory: .disclosure)
        ]),
        SettingsSection(rows: [
            SettingsRow(icon: R.image.setting.ic_category_about(),
                        title: R.string.localizable.about(),
                        accessory: .disclosure)
        ])
    ])
    
    private var membershipRow: SettingsRow {
        dataSource.sections[1].rows[0]
    }
    
    private let session: SignedInSession
    private var accountTask: Task<Void, Never>?
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        accountTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.settings()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        accountTask = Task { [weak self, client = session.client] in
            for await account in await client.accountUpdates() {
                self?.updateMembershipRow(account)
            }
        }
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        session.managedTasks.submit(RefreshAccountTask())
    }
    
    private func updateMembershipRow(_ account: Account) {
        let membership = account.userMembership
        membershipRow.subtitle = switch membership?.unexpiredPlan {
        case .advance:
            .icon(R.image.membership_advance_small()!)
        case .elite:
            .icon(R.image.membership_elite_small()!)
        case .prosperity:
            .icon(UserBadgeIcon.smallProsperityImage!)
        case nil:
            if membership?.plan == nil {
                .text(R.string.localizable.upgrade_plan())
            } else {
                .text(R.string.localizable.renew_plan())
            }
        }
    }
    
}

extension SettingsViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        Task {
            switch indexPath.section {
            case 0:
                let setting = switch indexPath.row {
                case 0:
                    AccountSettingViewController(session: session)
                case 1:
                    ChatsViewController(session: session)
                case 2:
                    NotificationAndConfirmationSettingsViewController(client: session.client, account: await session.client.account)
                default:
                    DataAndStorageSettingsViewController(client: session.client)
                }
                navigationController?.pushViewController(setting, animated: true)
            case 1:
                if let membership = await session.client.account.userMembership, let plan = membership.plan {
                    let setting = MembershipViewController(session: session, plan: plan, expiredAt: membership.expiredAt)
                    navigationController?.pushViewController(setting, animated: true)
                } else {
                    let buy = MembershipPlansViewController(session: session, selectedPlan: nil)
                    present(buy, animated: true)
                }
            case 2:
                let setting = AppearanceSettingsViewController(session: session)
                navigationController?.pushViewController(setting, animated: true)
            case 3:
                let setting = DesktopViewController(session: session)
                navigationController?.pushViewController(setting, animated: true)
            case 4:
                if indexPath.row == 0 {
                    CustomerServiceViewController.invoke(session: session, reportingTags: nil)
                } else {
                    let content = R.string.localizable.chat_on_mixin_content(session.client.identityNumber)
                    let controller = UIActivityViewController(activityItems: [content], applicationActivities: nil)
                    present(controller, animated: true, completion: nil)
                }
            default:
                let setting = AboutViewController(session: session)
                navigationController?.pushViewController(setting, animated: true)
            }
        }
    }
    
}
