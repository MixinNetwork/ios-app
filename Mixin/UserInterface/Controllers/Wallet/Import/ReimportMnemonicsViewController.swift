import UIKit
import MixinServices
import TIP

final class ReimportMnemonicsViewController: InputBIP39MnemonicsViewController {
    
    private enum ReimportError: Error {
        case missingPath
        case invalidChain(String)
        case mismatched
    }
    
    private struct Importable {
        let encryptedMnemonics: EncryptedBIP39Mnemonics
        let requiredAddresses: [CreateSigningWalletRequest.SignedAddress]
        let tronAddress: CreateSigningWalletRequest.SignedAddress?
    }
    
    private let wallet: Web3Wallet
    
    private var addresses: [Web3Address]?
    private var importable: Importable?
    
    init(wallet: Web3Wallet, encryptionKey: Data) {
        self.wallet = wallet
        super.init(encryptionKey: encryptionKey)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        DispatchQueue.global().async { [weak self, walletID=wallet.walletID] in
            let addresses = Web3AddressDAO.shared.addresses(walletID: walletID)
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                self.addresses = addresses
                self.detectPhrases(self)
            }
        }
    }
    
    override func confirm(_ sender: Any) {
        guard let importable else {
            return
        }
        if importable.requiredAddresses.isEmpty && importable.tronAddress == nil {
            save(mnemonics: importable.encryptedMnemonics)
            return
        }
        confirmButton.isBusy = true
        Task {
            do {
                if !importable.requiredAddresses.isEmpty {
                    let addresses = try await RouteAPI.updateWallet(
                        id: wallet.walletID,
                        appendingAddresses: importable.requiredAddresses
                    )
                    Web3AddressDAO.shared.save(addresses: addresses)
                }
                AppGroupKeychain.setImportedMnemonics(
                    importable.encryptedMnemonics,
                    forWalletID: wallet.walletID
                )
                if let tronAddress = importable.tronAddress {
                    do {
                        let addresses = try await RouteAPI.updateWallet(
                            id: wallet.walletID,
                            appendingAddresses: [tronAddress]
                        )
                        Web3AddressDAO.shared.save(addresses: addresses)
                    } catch {
                        Logger.general.warn(
                            category: "ReimportMnemonics",
                            message: "Deferred Tron address backfill for \(wallet.walletID): \(error)"
                        )
                    }
                }
                await MainActor.run {
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.wallet_candidate_imported())
                    navigationController?.popViewController(animated: true)
                }
            } catch {
                await MainActor.run {
                    self.errorDescriptionLabel.text = error.localizedDescription
                    self.errorDescriptionLabel.isHidden = false
                    self.confirmButton.isBusy = false
                }
            }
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
                let path = try DerivationPath(string: pathString)
                if let kind = Web3Chain.chain(chainID: address.chainID)?.kind {
                    let derivedAddress = switch kind {
                    case .bitcoin:
                        try mnemonics.checkedDerivationForBitcoin(path: path).address
                    case .pearl:
                        try mnemonics.checkedDerivationForPearl(path: path).address
                    case .evm:
                        try mnemonics.checkedDerivationForEVM(path: path).address
                    case .solana:
                        try mnemonics.checkedDerivationForSolana(path: path).address
                    case .tron:
                        try mnemonics.checkedDerivationForTron(path: path).address
                    }
                    if derivedAddress != address.destination {
                        throw ReimportError.mismatched
                    }
                } else if address.chainID == ChainID.litecoin {
#if !targetEnvironment(simulator)
                    var error: NSError?
                    let derivedAddress = BlockchainGenerateLitecoinAddressFromMnemonic(
                        mnemonics.joinedPhrases,
                        path.string,
                        &error
                    )
                    if let error {
                        throw error
                    }
                    if derivedAddress.caseInsensitiveCompare(address.destination) != .orderedSame {
                        throw ReimportError.mismatched
                    }
#endif
                } else {
                    throw ReimportError.invalidChain(address.chainID)
                }
            }
            let hasBitcoinAddress = addresses.contains { address in
                address.chainID == ChainID.bitcoin
            }
            let hasPearlAddress = addresses.contains { address in
                address.chainID == ChainID.pearl
            }
            let hasTronAddress = addresses.contains { address in
                address.chainID == ChainID.tron
            }
            var pendingRequiredAddresses: [CreateSigningWalletRequest.SignedAddress] = []
            let pendingTronAddress: CreateSigningWalletRequest.SignedAddress?
            if !hasBitcoinAddress || !hasPearlAddress || !hasTronAddress {
                let paths = addresses.compactMap(\.path)
                let index: Int?
                if !hasBitcoinAddress || !hasPearlAddress {
                    index = try SequentialWalletPathGenerator.walletIndex(paths: paths)
                } else {
                    do {
                        index = try SequentialWalletPathGenerator.walletIndex(paths: paths)
                    } catch {
                        Logger.general.warn(
                            category: "ReimportMnemonics",
                            message: "Skip Tron backfill for \(wallet.walletID): \(error)"
                        )
                        index = nil
                    }
                }
                if let index {
                    if !hasBitcoinAddress {
                        let path = try DerivationPath.bitcoin(index: index)
                        let derivation = try mnemonics.checkedDerivationForBitcoin(path: path)
                        let bitcoinAddress = try CreateSigningWalletRequest.SignedAddress(
                            destination: derivation.address,
                            chainID: ChainID.bitcoin,
                            path: path.string,
                            userID: myUserId
                        ) { message in
                            try Bitcoin.sign(message: message, with: derivation.privateKey)
                        }
                        pendingRequiredAddresses.append(bitcoinAddress)
                    }
                    if !hasPearlAddress {
                        let path = try DerivationPath.pearl(index: index)
                        let derivation = try mnemonics.checkedDerivationForPearl(path: path)
                        let pearlAddress = try CreateSigningWalletRequest.SignedAddress(
                            destination: derivation.address,
                            chainID: ChainID.pearl,
                            path: path.string,
                            userID: myUserId
                        ) { message in
                            try Pearl.sign(message: message, with: derivation.privateKey)
                        }
                        pendingRequiredAddresses.append(pearlAddress)
                    }
                    if !hasTronAddress {
                        let path = try DerivationPath.tron(index: index)
                        do {
                            let derivation = try mnemonics.checkedDerivationForTron(path: path)
                            pendingTronAddress = try CreateSigningWalletRequest.SignedAddress(
                                destination: derivation.address,
                                chainID: ChainID.tron,
                                path: path.string,
                                userID: myUserId
                            ) { (message: String) in
                                try Tron.signMessageV2(message, privateKey: derivation.privateKey)
                            }
                        } catch {
                            Logger.general.warn(
                                category: "ReimportMnemonics",
                                message: "Defer Tron address generation for \(wallet.walletID): \(error)"
                            )
                            pendingTronAddress = nil
                        }
                    } else {
                        pendingTronAddress = nil
                    }
                } else {
                    pendingTronAddress = nil
                }
            } else {
                pendingTronAddress = nil
            }
            let encryptedMnemonics = try EncryptedBIP39Mnemonics(
                mnemonics: mnemonics,
                key: encryptionKey
            )
            importable = Importable(
                encryptedMnemonics: encryptedMnemonics,
                requiredAddresses: pendingRequiredAddresses,
                tronAddress: pendingTronAddress,
            )
            errorDescriptionLabel.isHidden = true
            confirmButton.isEnabled = true
        } catch {
            Logger.general.error(category: "ReimportMnemonics", message: "\(error)")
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
        AppGroupKeychain.setImportedMnemonics(mnemonics, forWalletID: wallet.walletID)
        showAutoHiddenHud(style: .notification, text: R.string.localizable.wallet_candidate_imported())
        navigationController?.popViewController(animated: true)
    }
    
}
