import UIKit
import MixinClient

final class DeleteWalletViewController: UIViewController {
    
    let session: SignedInSession
    
    private let wallet: Web3Wallet
    private let onDeleted: () -> Void
    
    init(session: SignedInSession, wallet: Web3Wallet, onDeleted: @escaping () -> Void) {
        self.session = session
        self.wallet = wallet
        self.onDeleted = onDeleted
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        let label = UILabel()
        label.textColor = R.color.text_secondary()
        label.textAlignment = .center
        label.numberOfLines = 0
        label.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 14))
        label.adjustsFontForContentSizeCategory = true
        label.text = switch wallet.category.knownCase {
        case .classic, .importedMnemonic, .importedPrivateKey, .none:
            R.string.localizable.delete_common_wallet_description()
        case .watchAddress:
            R.string.localizable.delete_watch_wallet_description()
        }
        view.addSubview(label)
        label.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(36)
            make.trailing.equalToSuperview().offset(-36)
            make.top.equalToSuperview().offset(20)
            make.bottom.equalToSuperview().offset(-50)
        }
    }
    
}

extension DeleteWalletViewController: AuthenticationIntent {
    
    var intentTitle: String {
        R.string.localizable.delete_wallet_title()
    }
    
    var intentTitleIcon: UIImage? {
        nil
    }
    
    var intentSubtitleIconURL: AuthenticationIntentSubtitleIcon? {
        nil
    }
    
    var intentSubtitle: String {
        ""
    }
    
    var options: AuthenticationIntentOptions {
        [.neverRequestAddBiometricAuthentication, .becomesFirstResponderOnAppear, .viewUnderPINField, .destructiveTitle]
    }
    
    func authenticationViewController(
        _ controller: AuthenticationViewController,
        didInput pin: String,
        completion: @escaping @MainActor (AuthenticationViewController.AuthenticationResult) -> Void
    ) {
        Task { [session, wallet, onDeleted] in
            let walletID = wallet.walletID
            do {
                try await session.tip.verifyPIN(pin)
                try await session.route.web3.deleteWallet(id: walletID)
            } catch {
                completion(.failure(error: error, retry: .inputPINAgain))
                return
            }
            
            // The wallet no longer exists on the server. Inputting PIN again won't help with local failures
            let queue = session.client.managedTaskQueue
            await queue.cancel(key: ReviewPendingWeb3TransactionTask(walletID: walletID).key)
            await queue.cancel(key: ReviewPendingWeb3RawTransactionTask(walletID: walletID).key)
            await queue.cancel(key: SyncWeb3TransactionTask(walletID: walletID).key)
            await queue.cancel(key: RefreshWeb3WalletTokenTask(walletID: walletID).key)
            await queue.cancel(key: SyncWeb3OutputTask(walletID: walletID, assetID: AssetID.btc).key)
            await queue.cancel(key: SyncWeb3OutputTask(walletID: walletID, assetID: AssetID.pearl).key)
            await queue.cancel(key: SyncWeb3OrdersTask(walletID: walletID, refreshOpen: true).key)
            do {
                try await session.web3Store.wallets.deleteWallet(id: walletID)
            } catch {
                session.client.logs.web3.error(category: "DeleteWallet", message: "Failed to delete local wallet: \(error)")
            }
            do {
                switch wallet.category.knownCase {
                case .importedMnemonic:
                    try await session.client.secrets { [walletID] store in
                        try store.setImportedMnemonics(nil, forWalletID: walletID)
                    }
                case .importedPrivateKey:
                    try await session.client.secrets { [walletID] store in
                        try store.setImportedPrivateKey(nil, forWalletID: walletID)
                    }
                case .classic, .watchAddress, .none:
                    break
                }
            } catch {
                session.client.logs.web3.error(category: "DeleteWallet", message: "Failed to delete wallet secret: \(error)")
            }
            completion(.success)
            controller.presentingViewController?.dismiss(animated: true, completion: onDeleted)
        }
    }
    
    func authenticationViewControllerWillDismiss(_ controller: AuthenticationViewController) {
        
    }
    
}
