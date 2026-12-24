import UIKit
import MixinClient

final class UserCenterViewController: SettingsTableViewController {
    
    private let session: SignedInSession
    
    private var client: MixinClient {
        session.client
    }
    
    private lazy var dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [
            SettingsRow(icon: R.image.setting.category_membership(),
                        title: R.string.localizable.mixin_one(),
                        accessory: .disclosure),
            SettingsRow(icon: referralIconImage,
                        title: R.string.localizable.referral(),
                        accessory: .disclosure),
        ]),
        SettingsSection(rows: [
            SettingsRow(icon: R.image.ic_user_profile(),
                        title: R.string.localizable.profile(),
                        accessory: .disclosure),
            SettingsRow(icon: R.image.ic_user_qr_code(),
                        title: R.string.localizable.my_qr_code(),
                        accessory: .disclosure),
            SettingsRow(icon: R.image.ic_user_receive_money(),
                        title: R.string.localizable.receive_money(),
                        accessory: .disclosure),
        ]),
        SettingsSection(rows: [
            SettingsRow(icon: R.image.ic_user_chat(),
                        title: R.string.localizable.new_chat(),
                        accessory: .disclosure),
            SettingsRow(icon: R.image.ic_title_contact(),
                        title: R.string.localizable.new_group_chat(),
                        accessory: .disclosure),
        ]),
        SettingsSection(rows: [
            SettingsRow(icon: R.image.ic_user_add_contact(),
                        title: R.string.localizable.add_contact(),
                        accessory: .disclosure),
            SettingsRow(icon: R.image.ic_user_my_contact(),
                        title: R.string.localizable.my_contacts(),
                        accessory: .disclosure),
        ]),
        SettingsSection(rows: [
            SettingsRow(icon: R.image.ic_sticker_setting(),
                        title: R.string.localizable.settings(),
                        accessory: .disclosure),
        ]),
    ])
    
    private var account: Account
    private var accountTask: Task<Void, Never>?
    
    init(session: SignedInSession) {
        self.session = session
        self.account = session.client.accountSnapshot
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
        navigationItem.titleView = TransparentView()
        tableView.tableHeaderView = R.nib.userCenterTableHeaderView(withOwner: nil)
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        reloadAccount(account)
        accountTask = Task { [weak self, client] in
            for await account in await client.accountUpdates() {
                self?.account = account
                self?.reloadAccount(account)
            }
        }
    }
    
}

extension UserCenterViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let controller: UIViewController
        switch indexPath.section {
        case 0:
            switch indexPath.row {
            case 0:
                if let membership = account.userMembership, let plan = membership.plan {
                    controller = MembershipViewController(session: session, plan: plan, expiredAt: membership.expiredAt)
                } else {
                    let buy = MembershipPlansViewController(session: session, selectedPlan: nil)
                    present(buy, animated: true)
                    return
                }
            default:
                UIApplication.shared.homeNavigationController?.presentReferralPage()
                session.badges.markViewed(.referral)
                return
            }
        case 1:
            switch indexPath.row {
            case 0:
                controller = UserProfileViewController(session: session, user: .createUser(from: account))
            case 1:
                showMyQrCode()
                return
            default:
                showMyMoneyReceivingCode()
                return
            }
        case 2:
            switch indexPath.row {
            case 0:
                controller = ContactsViewController(session: session, showAddContactButton: false)
            default:
                controller = AddMemberViewController(session: session, appendingTo: nil)
            }
        case 3:
            switch indexPath.row {
            case 0:
                controller = AddContactViewController(session: session)
            default:
                controller = ContactsViewController(session: session, showAddContactButton: true)
            }
        default:
            controller = SettingsViewController(session: session)
        }
        navigationController?.pushViewController(controller, animated: true)
    }
    
}

extension UserCenterViewController {
    
    private func reloadAccount(_ account: Account) {
        let plan = account.membership.flatMap { membership in
            User.Membership(
                plan: membership.plan.flatMap { User.Membership.Plan(rawValue: $0.rawValue) },
                expiredAt: membership.expiredAt,
            ).unexpiredPlan
        }
        title = account.fullName
        if let headerView = tableView.tableHeaderView as? UserCenterTableHeaderView {
            headerView.avatarImageView.setImage(with: account)
            headerView.nameLabel.text = account.fullName
            if let image = plan?.contactBadge {
                headerView.membershipImageView.image = image
                headerView.membershipImageView.isHidden = false
                headerView.addMembershipButton(target: self, action: #selector(self.buyMembership(_:)))
            } else {
                headerView.membershipImageView.image = nil
                headerView.membershipImageView.isHidden = true
                headerView.removeMembershipButton()
            }
            headerView.identityNumberLabel.text = R.string.localizable.contact_mixin_id(account.identityNumber)
        }
        let membershipRow = dataSource.sections[0].rows[0]
        let badge: UIImage? = switch plan {
        case .advance:
            R.image.membership_advance_medium()
        case .elite:
            R.image.membership_elite_medium()
        case .prosperity:
            UserBadgeIcon.mediumProsperityImage
        case nil:
            nil
        }
        if let badge {
            membershipRow.subtitle = .icon(badge)
        } else {
            membershipRow.subtitle = if account.membership?.plan == nil {
                .text(R.string.localizable.upgrade_plan())
            } else {
                .text(R.string.localizable.renew_plan())
            }
        }
    }
    
    @objc private func buyMembership(_ sender: Any) {
        guard let plan = account.userMembership?.unexpiredPlan else {
            return
        }
        let buyingPlan = SafeMembership.Plan(userMembershipPlan: plan)
        let plans = MembershipPlansViewController(session: session, selectedPlan: buyingPlan)
        present(plans, animated: true)
    }
    
    private func showMyQrCode() {
        let qrCode = QRCodeViewController(account: account)
        present(qrCode, animated: true)
    }
    
    private func showMyMoneyReceivingCode() {
        let receiveMoney = ReceiveMoneyViewController(session: session, account: account)
        navigationController?.pushViewController(receiveMoney, animated: true)
    }
    
}
