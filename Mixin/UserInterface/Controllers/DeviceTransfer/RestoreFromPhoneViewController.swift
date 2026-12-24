import UIKit
import MixinClient

class RestoreFromPhoneViewController: DeviceTransferSettingViewController {
    
    private let session: SignedInSession
    private lazy var authorization = LocalNetworkAuthorization(logger: session.client.logs.general)
    private let networkMonitor = NetworkPathMonitor()
    
    private lazy var dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [SettingsRow(title: R.string.localizable.scan_to_restore(), titleStyle: .highlighted)])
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
        title = R.string.localizable.restore_from_another_phone()
        tableHeaderView.imageView.image = R.image.setting.ic_transfer_phone()
        tableHeaderView.label.attributedText = makeDescription()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        networkMonitor.start(onAvailabilityChange: { _ in })
    }
    
}

extension RestoreFromPhoneViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard networkMonitor.currentStatus?.isWiFiOrEthernet == true else {
            session.client.logs.general.info(category: "RestoreFromPhone", message: "Network is not reachable")
            alert(R.string.localizable.devices_on_same_network())
            return
        }
        tableView.isUserInteractionEnabled = false
        authorization.requestAuthorization { [weak self] isAuthorized in
            guard let self else {
                return
            }
            self.tableView.isUserInteractionEnabled = true
            if isAuthorized {
                let scanner = QRCodeScannerViewController()
                scanner.delegate = self
                self.navigationController?.pushViewController(scanner, animated: true)
            } else {
                session.client.logs.general.info(category: "RestoreFromPhone", message: "LocalNetwork is not authorized")
                self.alertSettings(R.string.localizable.local_network_unable_accessed())
            }
        }
    }
    
}

extension RestoreFromPhoneViewController: QRCodeScannerViewControllerDelegate {
    
    func qrCodeScannerViewController(
        _ controller: QRCodeScannerViewController,
        didScan string: String,
    ) {
        guard let url = URL(string: string), case let .deviceTransfer(command) = MixinURL(url: url) else {
            alert(R.string.localizable.unrecognized_codes())
            return
        }
        guard command.version == DeviceTransferCommand.localVersion, case let .push(context) = command.action else {
            alert(R.string.localizable.transfer_protocol_version_not_matched())
            return
        }
        guard context.userID == session.client.userID else {
            alert(R.string.localizable.unable_synced_between_different_account())
            return
        }
        let client = DeviceTransferClient(
            client: session.client,
            hostname: context.hostname,
            port: context.port,
            code: context.code,
            key: context.key,
            remotePlatform: command.platform,
        )
        let progress = DeviceTransferProgressViewController(
            session: session,
            connection: .client(client, .phone),
        )
        navigationController?.pushViewController(progress, animated: true)
        client.start()
    }
    
}

extension RestoreFromPhoneViewController {
    
    private func makeDescription() -> NSAttributedString {
        let indentation: CGFloat = 10
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.tabStops = [NSTextTab(textAlignment: .left, location: indentation)]
        paragraphStyle.defaultTabInterval = indentation
        paragraphStyle.lineSpacing = 2
        paragraphStyle.paragraphSpacing = 6
        paragraphStyle.headIndent = indentation
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.scaledFont(ofSize: 14, weight: .regular),
            .foregroundColor: R.color.text()!,
            .paragraphStyle: paragraphStyle
        ]
        let bulletAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.scaledFont(ofSize: 14, weight: .regular),
            .foregroundColor: R.color.text_tertiary()!
        ]
        let bullet = "• "
        let strings = [
            R.string.localizable.old_device_is_waiting(),
            R.string.localizable.scan_to_restore_hint(),
            R.string.localizable.keep_running_foreground()
        ]
        let bulletListString = NSMutableAttributedString()
        for string in strings {
            let formattedString: String
            if string == strings.last {
                formattedString = bullet + string
            } else {
                formattedString = bullet + string + "\n"
            }
            let attributedString = NSMutableAttributedString(string: formattedString, attributes: textAttributes)
            let rangeForBullet = NSString(string: formattedString).range(of: bullet)
            attributedString.addAttributes(bulletAttributes, range: rangeForBullet)
            bulletListString.append(attributedString)
        }
        return bulletListString
    }
    
}
