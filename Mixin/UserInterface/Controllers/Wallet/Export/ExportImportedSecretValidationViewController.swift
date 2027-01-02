import UIKit
import MixinClient
import MixinFoundation
import TIP

final class ExportImportedSecretValidationViewController: ErrorReportingPINValidationViewController {
    
    private enum ExportError: Error {
        case mismatch
    }
    
    let session: SignedInSession
    
    private let secret: ExportingSecret
    
    init(session: SignedInSession, secret: ExportingSecret) {
        self.session = session
        self.secret = secret
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        titleLabel.text = R.string.localizable.enter_your_pin_to_continue()
    }
    
    override func continueAction(_ sender: Any) {
        isBusy = true
        let pin = pinField.text
        Task { [weak self, session, secret] in
            do {
                let tip = session.tip
                let key = try await tip.importedWalletEncryptionKey(pin: pin)
                switch secret {
                case let .mnemonics(encryptedMnemonics):
                    let mnemonics = try encryptedMnemonics.decrypt(with: key)
                    let view = ExportImportedMnemonicsViewController(mnemonics: mnemonics)
                    self?.navigationController?.pushViewController(replacingCurrent: view, animated: true)
                case let .privateKeyFromMnemonics(encryptedMnemonics, kind, path):
                    let mnemonics = try encryptedMnemonics.decrypt(with: key)
                    var error: NSError?
                    let privateKey: String
                    switch kind {
                    case .bitcoin:
                        let derivation = try mnemonics.checkedDerivationForBitcoin(path: path)
                        privateKey = try Bitcoin.wif(privateKey: derivation.privateKey)
                        let crossCheckPrivateKey = BlockchainExportBitcoinPrivateKey(mnemonics.joinedPhrases, path.string, &error)
                        if let error {
                            throw error
                        } else if privateKey != crossCheckPrivateKey {
                            throw ExportError.mismatch
                        }
                    case .pearl:
                        let derivation = try mnemonics.checkedDerivationForPearl(path: path)
                        privateKey = try Pearl.wif(privateKey: derivation.privateKey)
                        let crossCheckPrivateKey = BlockchainExportBitcoinPrivateKey(mnemonics.joinedPhrases, path.string, &error)
                        if let error {
                            throw error
                        } else if privateKey != crossCheckPrivateKey {
                            throw ExportError.mismatch
                        }
                    case .evm:
                        let data = try mnemonics.checkedDerivationForEVM(path: path).privateKey
                        privateKey = "0x" + data.hexEncodedString()
                        let crossCheckPrivateKey = BlockchainExportEvmPrivateKey(mnemonics.joinedPhrases, path.string, &error)
                        if let error {
                            throw error
                        } else if privateKey != crossCheckPrivateKey {
                            throw ExportError.mismatch
                        }
                    case .solana:
                        let derivation = try mnemonics.checkedDerivationForSolana(path: path)
                        privateKey = try Solana.keyPair(derivation: derivation)
                        let crossCheckPrivateKey = BlockchainExportSolanaPrivateKey(mnemonics.joinedPhrases, path.string, &error)
                        if let error {
                            throw error
                        } else if privateKey != crossCheckPrivateKey {
                            throw ExportError.mismatch
                        }
                    }
                    let view = PrivateKeyViewController(privateKey: privateKey)
                    self?.navigationController?.pushViewController(replacingCurrent: view, animated: true)
                case let .privateKey(encryptedPrivateKey, kind):
                    let privateKey = try encryptedPrivateKey.decrypt(with: key)
                    let displayPrivateKey = switch kind {
                    case .bitcoin:
                        try Bitcoin.wif(privateKey: privateKey)
                    case .pearl:
                        try Pearl.wif(privateKey: privateKey)
                    case .evm:
                        "0x" + privateKey.hexEncodedString()
                    case .solana:
                        try Solana.keyPair(privateKey: privateKey)
                    }
                    let view = PrivateKeyViewController(privateKey: displayPrivateKey)
                    self?.navigationController?.pushViewController(replacingCurrent: view, animated: true)
                }
            } catch {
                self?.handle(error: error)
            }
        }
    }
    
}
