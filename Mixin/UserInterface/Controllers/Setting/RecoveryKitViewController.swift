import UIKit
import MixinClient

final class RecoveryKitViewController: SettingsTableViewController {
    
    private let session: SignedInSession
    
    private let dataSource = SettingsDataSource(sections: [])
    
    private let tableHeaderView = R.nib.imageTextTableHeaderView(withOwner: nil)!
    private let tableFooterView = RecoveryKitFooterView()
    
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
        title = R.string.localizable.recovery_kit()
        tableHeaderView.imageView.image = R.image.recovery_header()
        tableHeaderView.textView.attributedText = .walletIntroduction()
        tableView.tableHeaderView = tableHeaderView
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        reloadData(account)
        accountTask = Task { [weak self, client = session.client] in
            for await account in await client.accountUpdates() {
                self?.reloadData(account)
            }
        }
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        tableHeaderView.sizeToFit(tableView: tableView)
        reloadTableFooterView()
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory {
            tableHeaderView.sizeToFit(tableView: tableView)
            reloadTableFooterView()
        }
    }
    
    private func reloadData(_ account: Account) {
        self.account = account
        let section = SettingsSection(rows: [
            SettingsRow(
                title: R.string.localizable.mobile_number(),
                subtitle: account.isAnonymous ? R.string.localizable.set_up() : R.string.localizable.added(),
                accessory: .disclosure
            ),
            SettingsRow(
                title: R.string.localizable.mnemonic_phrase(),
                subtitle: account.hasSaltExported ? R.string.localizable.backed_up() : R.string.localizable.not_backed_up(),
                accessory: .disclosure
            ),
            SettingsRow(
                title: R.string.localizable.emergency_contact(),
                subtitle: account.hasEmergencyContact ? R.string.localizable.added() : R.string.localizable.set_up(),
                accessory: .disclosure
            ),
        ])
        dataSource.reloadSections([section])
    }
    
    private func reloadTableFooterView() {
        tableView.tableFooterView = nil
        tableView.layoutIfNeeded()
        let sizeToFit = CGSize(width: view.bounds.width, height: UIView.layoutFittingExpandedSize.height)
        let contentSize = tableFooterView.sizeThatFits(sizeToFit)
        let emptyHeight = tableView.frame.height - tableView.safeAreaInsets.vertical - tableView.contentSize.height
        tableFooterView.frame.size = CGSize(width: contentSize.width, height: max(contentSize.height, emptyHeight))
        tableView.tableFooterView = tableFooterView
    }
    
}

extension RecoveryKitViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let next: UIViewController
        switch indexPath.row {
        case 0:
            if let number = account.phone, !account.isAnonymous {
                next = ChangeMobileNumberViewController(session: session, phoneNumber: number)
            } else {
                UserOperationAnalytics.addMobileNumberSource = .recoveryKitGuide
                next = AddMobileNumberViewController(session: session)
            }
        case 1:
            next = ExportMnemonicPhrasesViewController(session: session)
        default:
            if account.isAnonymous {
                UserOperationAnalytics.addMobileNumberSource = .recoveryKitGuide
                let tip = PopupTipViewController(session: session, tip: .addMobileNumber(.setRecoveryContact))
                present(tip, animated: true)
                return
            } else if account.hasEmergencyContact {
                next = ViewRecoveryContactViewController(session: session)
            } else {
                next = AddRecoveryContactViewController(session: session)
            }
        }
        navigationController?.pushViewController(next, animated: true)
    }
    
    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        .leastNormalMagnitude
    }
    
}
