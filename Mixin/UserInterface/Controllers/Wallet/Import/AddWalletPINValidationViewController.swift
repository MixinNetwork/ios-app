import UIKit
import MixinClient

final class AddWalletPINValidationViewController: ErrorReportingPINValidationViewController {
    
    enum Action {
        case addWallet(AddWalletMethod)
        case reimportMnemonics(Web3Wallet)
        case reimportPrivateKey(Web3Wallet, Web3Chain.Kind)
    }
    
    let session: SignedInSession
    
    private let action: Action
    
    init(session: SignedInSession, action: Action) {
        self.session = session
        self.action = action
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        switch action {
        case .addWallet(.create):
            titleLabel.text = R.string.localizable.enter_pin_create_wallet()
            continueButton.setTitle(R.string.localizable.create_new_wallet(), for: .normal)
        default:
            titleLabel.text = R.string.localizable.enter_your_pin_to_continue()
            continueButton.setTitle(R.string.localizable.continue(), for: .normal)
        }
    }
    
    override func continueAction(_ sender: Any) {
        isBusy = true
        let pin = pinField.text
        Task {
            do {
                let tip = session.tip
                switch action {
                case let .addWallet(method):
                    switch method {
                    case .create:
                        let nameIndex = try await SequentialWalletNameGenerator.nextNameIndex(store: session.web3Store, category: .common)
                        let pathIndex = try await SequentialWalletPathGenerator.nextPathIndex(store: session.web3Store, walletCategory: .classic)
                        let addresses = try await tip.deriveAddresses(pin: pin, index: pathIndex)
                        let request = CreateSigningWalletRequest(
                            name: R.string.localizable.common_wallet_index("\(nameIndex)"),
                            category: .classic,
                            addresses: addresses
                        )
                        let importing = AddWalletImportingViewController(
                            session: session,
                            importingWallet: .byCreating(request: request)
                        )
                        navigationController?.pushViewController(replacingCurrent: importing, animated: true)
                    case .privateKey:
                        let key = try await tip.importedWalletEncryptionKey(pin: pin)
                        let input = AddWalletInputPrivateKeyViewController(session: session, encryptionKey: key)
                        self.navigationController?.pushViewController(replacingCurrent: input, animated: true)
                    case .mnemonics:
                        let key = try await tip.importedWalletEncryptionKey(pin: pin)
                        let input = AddWalletInputMnemonicsViewController(session: session, encryptionKey: key)
                        self.navigationController?.pushViewController(replacingCurrent: input, animated: true)
                    case .watch:
                        try await session.tip.verifyPIN(pin)
                        let input = AddWalletInputAddressViewController(session: session)
                        self.navigationController?.pushViewController(replacingCurrent: input, animated: true)
                    }
                case let .reimportMnemonics(wallet):
                    let key = try await tip.importedWalletEncryptionKey(pin: pin)
                    let input = ReimportMnemonicsViewController(session: session, wallet: wallet, encryptionKey: key)
                    self.navigationController?.pushViewController(replacingCurrent: input, animated: true)
                case let .reimportPrivateKey(wallet, kind):
                    let key = try await tip.importedWalletEncryptionKey(pin: pin)
                    let input = ReimportPrivateKeyViewController(
                        session: session,
                        wallet: wallet,
                        kind: kind,
                        encryptionKey: key
                    )
                    self.navigationController?.pushViewController(replacingCurrent: input, animated: true)
                }
            } catch {
                self.pinField.clear()
                self.isBusy = false
                if PINVerificationFailureHandler.canHandle(error: error) {
                    let description = await PINVerificationFailureHandler.handle(
                        error: error,
                        client: session.client,
                    )
                    self.alert(description)
                } else {
                    self.handle(error: error)
                }
            }
        }
    }
    
}
