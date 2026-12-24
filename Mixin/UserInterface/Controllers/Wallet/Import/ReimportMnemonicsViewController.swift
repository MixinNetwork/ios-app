import UIKit
import MixinClient

final class ReimportMnemonicsViewController: InputBIP39MnemonicsViewController {
    
    private enum ReimportError: Error {
        case missingPath
        case invalidChain(String)
        case mismatched
    }
    
    private struct Importable {
        let encryptedMnemonics: EncryptedBIP39Mnemonics
        let addresses: [CreateSigningWalletRequest.SignedAddress]?
    }
    
    private let wallet: Web3Wallet
    
    private var addresses: [Web3Address]?
    private var importable: Importable?
    
    init(session: SignedInSession, wallet: Web3Wallet, encryptionKey: Data) {
        self.wallet = wallet
        super.init(session: session, encryptionKey: encryptionKey)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        Task { [weak self, session, walletID=wallet.walletID] in
            do {
                let addresses = try await session.web3Store.addresses.addresses(walletID: walletID)
                guard let self else {
                    return
                }
                self.addresses = addresses
                self.detectPhrases(self)
            } catch {
                session.client.logs.reportWalletError(error, category: "ReimportMnemonicsViewController")
            }
        }
    }
    
    override func confirm(_ sender: Any) {
        guard let importable else {
            return
        }
        if let addresses = importable.addresses {
            confirmButton.isBusy = true
            Task {
                do {
                    let addresses = try await session.route.web3.updateWallet(
                        id: wallet.walletID,
                        appendingAddresses: addresses
                    )
                    try await session.web3Store.addresses.save(addresses: addresses)
                    self.save(mnemonics: importable.encryptedMnemonics)
                } catch {
                    self.errorDescriptionLabel.text = error.localizedDescription
                    self.errorDescriptionLabel.isHidden = false
                    self.confirmButton.isBusy = false
                }
            }
        } else {
            save(mnemonics: importable.encryptedMnemonics)
        }
    }
    
    override func detectPhrases(_ sender: Any) {
        let phrases = self.textFieldPhrases
        guard let addresses, !phrases.contains(where: \.isEmpty) else {
            importable = nil
            errorDescriptionLabel.isHidden = true
            confirmButton.isEnabled = false
            return
        }
        do {
            let mnemonics = try BIP39Mnemonics(phrases: phrases)
            for address in addresses {
                guard let pathString = address.path else {
                    throw ReimportError.missingPath
                }
                guard let kind = Web3Chain.chain(chainID: address.chainID)?.kind else {
                    throw ReimportError.invalidChain(address.chainID)
                }
                let path = try DerivationPath(string: pathString)
                let derivedAddress = switch kind {
                case .bitcoin:
                    try mnemonics.checkedDerivationForBitcoin(path: path).address
                case .pearl:
                    try mnemonics.checkedDerivationForPearl(path: path).address
                case .evm:
                    try mnemonics.checkedDerivationForEVM(path: path).address
                case .solana:
                    try mnemonics.checkedDerivationForSolana(path: path).address
                }
                if derivedAddress != address.destination {
                    throw ReimportError.mismatched
                }
            }
            let hasBitcoinAddress = addresses.contains { address in
                address.chainID == ChainID.bitcoin
            }
            let hasPearlAddress = addresses.contains { address in
                address.chainID == ChainID.pearl
            }
            var pendingUpdateAddresses: [CreateSigningWalletRequest.SignedAddress] = []
            let index = try SequentialWalletPathGenerator.maxIndex(
                paths: addresses.compactMap(\.path)
            )
            if !hasBitcoinAddress {
                let path = try DerivationPath.bitcoin(index: index)
                let derivation = try mnemonics.checkedDerivationForBitcoin(path: path)
                let bitcoinAddress = try CreateSigningWalletRequest.SignedAddress(
                    destination: derivation.address,
                    chainID: ChainID.bitcoin,
                    path: path.string,
                    userID: session.client.userID
                ) { message in
                    try Bitcoin.sign(message: message, with: derivation.privateKey)
                }
                pendingUpdateAddresses.append(bitcoinAddress)
            }
            if !hasPearlAddress {
                let path = try DerivationPath.pearl(index: index)
                let derivation = try mnemonics.checkedDerivationForPearl(path: path)
                let pearlAddress = try CreateSigningWalletRequest.SignedAddress(
                    destination: derivation.address,
                    chainID: ChainID.pearl,
                    path: path.string,
                    userID: session.client.userID
                ) { message in
                    try Pearl.sign(message: message, with: derivation.privateKey)
                }
                pendingUpdateAddresses.append(pearlAddress)
            }
            let encryptedMnemonics = try EncryptedBIP39Mnemonics(
                mnemonics: mnemonics,
                key: encryptionKey
            )
            importable = Importable(
                encryptedMnemonics: encryptedMnemonics,
                addresses: pendingUpdateAddresses.isEmpty ? nil : pendingUpdateAddresses
            )
            errorDescriptionLabel.isHidden = true
            confirmButton.isEnabled = true
        } catch {
            session.client.logs.general.error(category: "ReimportMnemonics", message: "\(error)")
            importable = nil
            errorDescriptionLabel.text = switch error {
            case ReimportError.mismatched:
                R.string.localizable.invalid_secret_for_wallet(R.string.localizable.mnemonic_phrase())
            default:
                R.string.localizable.invalid_mnemonic_phrase()
            }
            errorDescriptionLabel.isHidden = false
            confirmButton.isEnabled = false
        }
    }
    
    private func save(mnemonics: EncryptedBIP39Mnemonics) {
        Task {
            do {
                try await session.client.secrets { [walletID = wallet.walletID, mnemonics] store in
                    try store.setImportedMnemonics(mnemonics, forWalletID: walletID)
                }
                showAutoHiddenHud(style: .notification, text: R.string.localizable.wallet_candidate_imported())
                navigationController?.popViewController(animated: true)
            } catch {
                confirmButton.isBusy = false
                errorDescriptionLabel.text = error.localizedDescription
                errorDescriptionLabel.isHidden = false
            }
        }
    }
    
}
