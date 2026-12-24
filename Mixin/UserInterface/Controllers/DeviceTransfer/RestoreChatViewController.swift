import UIKit
import MixinClient

final class RestoreChatViewController: UIViewController, CheckSessionEnvironmentChild {
    
    @IBOutlet weak var tableView: UITableView!
    
    private let session: SignedInSession
    
    private var icloudBackupExists: Bool {
        guard let backupURL = backupURL(identityNumber: session.client.identityNumber) else {
            return false
        }
        let exists = backupURL.appendingPathComponent(backupDatabaseName).isStoredCloud
            || backupURL.appendingPathComponent("mixin.backup.db").isStoredCloud
        return exists
    }
    
    init(session: SignedInSession) {
        self.session = session
        let nib = R.nib.restoreChatView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:))
        )
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(R.nib.restoreChatTableViewCell)
        tableView.tableHeaderView = UIView()
        tableView.tableFooterView = UIView()
    }
    
    @IBAction func skipButton(_ sender: Any) {
        EventReporting.report(event: .loginRestore, tags: ["type": "skip"])
        session.client.logs.general.info(category: "RestoreChat", message: "Restoration skipped")
        session.client.userDefaults.account[.canRestoreFromPhone] = false
        session.client.userDefaults.account[.canRestoreMedia] = false
        checkSessionEnvironmentAgain()
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "sign_up"],
        )
    }
    
}

extension RestoreChatViewController: UITableViewDelegate, UITableViewDataSource {
    
    func numberOfSections(in tableView: UITableView) -> Int {
        icloudBackupExists ? 2 : 1
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        1
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.restore_chat, for: indexPath)!
        cell.imageView?.tintColor = R.color.icon_tint()
        if indexPath.section == 0 {
            cell.titleLabel.text = R.string.localizable.restore_from_another_phone()
            cell.detailLabel.text = R.string.localizable.transfer_from_phone_hint()
            cell.imageView?.image = R.image.setting.ic_chat_restore_phone()
        } else {
            cell.titleLabel.text = R.string.localizable.restore_from_icloud()
            cell.detailLabel.text = R.string.localizable.restore_chat_from_icloud()
            cell.imageView?.image = R.image.setting.ic_chat_restore_cloud()
        }
        return cell
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let next: UIViewController
        if indexPath.section == 0 {
            next = RestoreFromPhoneViewController(session: session)
            EventReporting.report(event: .loginRestore, tags: ["type": "another_phone"])
        } else {
            next = RestoreFromCloudViewController(session: session)
            EventReporting.report(event: .loginRestore, tags: ["type": "icloud"])
        }
        navigationController?.pushViewController(next, animated: true)
    }
    
    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        10
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        0
    }
    
}
