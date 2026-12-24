import UIKit
import MixinClient

final class UTXODiagnosticViewController: SettingsTableViewController {
    
    private let session: SignedInSession
    
    private let dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [
            SettingsRow(title: "Reveal Public SpendKey", accessory: .none),
        ]),
        SettingsSection(rows: [
            SettingsRow(title: "Reveal Outputs", accessory: .disclosure),
        ]),
        SettingsSection(rows: [
            SettingsRow(title: "Delete Salt", titleStyle: .destructive, accessory: .none),
        ]),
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
        title = "UTXO"
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
    }
    
}

extension UTXODiagnosticViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        switch (indexPath.section, indexPath.row) {
        case (0, 0):
            let reveal = RevealPublicSpendKeyIntent(tip: session.tip)
            reveal.onReveal = { (publicKey) in
                let alert = UIAlertController(title: "Copy Public SpendKey", message: publicKey, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: R.string.localizable.copy(), style: .default, handler: { _ in
                    UIPasteboard.general.string = publicKey
                }))
                alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel))
                self.present(alert, animated: true)
            }
            let authentication = AuthenticationViewController(session: session, intent: reveal)
            present(authentication, animated: true)
        case (1, 0):
            let outputs = OutputsViewController(session: session, kernelAssetID: nil)
            navigationController?.pushViewController(outputs, animated: true)
        case (2, 0):
            Task {
                do {
                    try await session.client.secrets { store in
                        try store.removeData(for: .tipEncryptedSalt)
                    }
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.done())
                } catch {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        default:
            break
        }
    }
    
}
