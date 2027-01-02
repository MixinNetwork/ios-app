import UIKit
import MixinClient

class TransferToPhoneViewController: DeviceTransferSettingViewController {
    
    private let session: SignedInSession
    private let networkMonitor = NetworkPathMonitor()
    
    private lazy var dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [SettingsRow(title: R.string.localizable.transfer_now(), titleStyle: .highlighted)])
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
        title = R.string.localizable.transfer_to_another_phone()
        tableHeaderView.imageView.image = R.image.setting.ic_transfer_phone()
        tableHeaderView.label.text = R.string.localizable.transfer_hint()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        networkMonitor.start(onAvailabilityChange: { _ in })
    }
    
}

extension TransferToPhoneViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard networkMonitor.currentStatus?.isWiFiOrEthernet == true else {
            session.client.logs.general.info(category: "TransferToPhone", message: "Network is not reachable")
            alert(R.string.localizable.devices_on_same_network())
            return
        }
        let controller = TransferToPhoneQRCodeViewController(session: session)
        navigationController?.pushViewController(controller, animated: true)
    }
    
}
