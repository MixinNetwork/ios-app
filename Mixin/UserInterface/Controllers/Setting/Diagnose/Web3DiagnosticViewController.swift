import UIKit
import MixinClient

final class Web3DiagnosticViewController: SettingsTableViewController {
    
    private let session: SignedInSession
    
    private let dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [
            SettingsRow(title: "Disconnect All Dapps", accessory: .disclosure),
        ]),
        SettingsSection(rows: [
            SettingsRow(title: "Reset Transactions", accessory: .disclosure),
        ]),
        SettingsSection(rows: [
            SettingsRow(
                title: "Low EVM Fee",
                accessory: .switch(
                    isOn: Web3Diagnostic.usesLowEVMFeeOnce,
                    isEnabled: true
                )
            ),
            SettingsRow(
                title: "Disable Gasless (Debug Build)",
                accessory: .switch(
                    isOn: Web3Diagnostic.disableGasless,
                    isEnabled: true
                )
            ),
        ]),
        SettingsSection(rows: [
            SettingsRow(title: "Remove Imported Secrets", accessory: .disclosure),
        ]),
        SettingsSection(rows: [
            SettingsRow(title: "Reset Trade Orders"),
        ]),
        SettingsSection(rows: [
            SettingsRow(title: "Delete Safe Vaults"),
        ]),
        SettingsSection(rows: [
            SettingsRow(title: "Reveal Outputs", accessory: .disclosure),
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
        title = "Web3"
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(switchEVMFee(_:)),
            name: SettingsRow.accessoryDidChangeNotification,
            object: dataSource.sections[2].rows[0]
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(switchGasless(_:)),
            name: SettingsRow.accessoryDidChangeNotification,
            object: dataSource.sections[2].rows[1]
        )
    }
    
    @objc private func switchEVMFee(_ notification: Notification) {
        guard let row = notification.object as? SettingsRow else {
            return
        }
        guard case let .switch(isOn, _) = row.accessory else {
            return
        }
        Web3Diagnostic.usesLowEVMFeeOnce = isOn
    }
    
    @objc private func switchGasless(_ notification: Notification) {
        guard let row = notification.object as? SettingsRow else {
            return
        }
        guard case let .switch(isOn, _) = row.accessory else {
            return
        }
        Web3Diagnostic.disableGasless = isOn
    }
    
}

extension Web3DiagnosticViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        switch (indexPath.section, indexPath.row) {
        case (0, 0):
            session.walletConnect.disconnectAllSessions()
            showAutoHiddenHud(style: .notification, text: R.string.localizable.done())
        case (1, 0):
            let web3Store = session.web3Store
            Task { @MainActor in
                do {
                    try await web3Store.transactions.deleteAll()
                    let walletIDs = try await web3Store.wallets.walletIDs()
                    for walletID in walletIDs {
                        let destinations = try await web3Store.addresses.destinations(walletID: walletID)
                        try await web3Store.properties.deleteTransactionOffset(addresses: Array(destinations))
                    }
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.deleted())
                } catch {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        case (3, 0):
            Task {
                do {
                    try await session.client.secrets { store in
                        try store.removeData(for: .importedWalletMnemonics)
                        try store.removeData(for: .importedWalletPrivateKeys)
                    }
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.deleted())
                } catch {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        case (4, 0):
            let web3Store = session.web3Store
            Task { @MainActor in
                do {
                    try await web3Store.orders.deleteAll()
                    try await web3Store.properties.deleteAllOrderOffsets()
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.deleted())
                } catch {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        case (5, 0):
            let web3Store = session.web3Store
            Task { @MainActor in
                do {
                    try await web3Store.safeWallets.replace(wallets: [], tokens: [])
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.deleted())
                } catch {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        case (6, 0):
            let outputs = Web3OutputsViewController(web3Store: session.web3Store, token: nil)
            navigationController?.pushViewController(outputs, animated: true)
        default:
            break
        }
    }
    
}
