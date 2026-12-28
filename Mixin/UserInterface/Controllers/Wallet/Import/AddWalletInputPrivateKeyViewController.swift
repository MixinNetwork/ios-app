import UIKit
import MixinServices
import TIP

final class AddWalletInputPrivateKeyViewController: AddWalletInputOnChainInfoViewController {
    
    private enum LoadKeyError: Error {
        case invalidInput
        case invalidLength
        case mismatchedKeyPair
        case mismatchedAddress
        case alreadyImported
    }
    
    private struct Wallet {
        let privateKey: EncryptedPrivateKey
        let address: CreateSigningWalletRequest.SignedAddress
    }
    
    private let encryptionKey: Data
    
    private var wallet: Wallet? {
        didSet {
            continueButton.isEnabled = wallet != nil
        }
    }
    
    init(encryptionKey: Data) {
        self.encryptionKey = encryptionKey
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.import_private_key()
        let descriptionLabel = InsetLabel()
        descriptionLabel.contentInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        descriptionLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
        descriptionLabel.textColor = R.color.text_tertiary()
        descriptionLabel.numberOfLines = 0
        descriptionLabel.text = R.string.localizable.private_key_storage_description()
        contentStackView.addArrangedSubview(descriptionLabel)
        continueButton.configuration?.title = R.string.localizable.import()
    }
    
    override func continueToNext(_ sender: Any) {
        guard let wallet else {
            return
        }
        let nameIndex = SequentialWalletNameGenerator.nextNameIndex(category: .common)
        let request = CreateSigningWalletRequest(
            name: R.string.localizable.common_wallet_index("\(nameIndex)"),
            category: .importedPrivateKey,
            addresses: [wallet.address]
        )
        let importing = AddWalletImportingViewController(
            importingWallet: .byPrivateKey(key: wallet.privateKey, request: request)
        )
        navigationController?.pushViewController(importing, animated: true)
    }
    
    override func reloadViews(chain: Web3Chain) {
        super.reloadViews(chain: chain)
        inputPlaceholderLabel.text = switch selectedChain.kind {
        case .bitcoin, .pearl:
            R.string.localizable.bitcoin_private_key_hint()
        case .evm, .tron:
            R.string.localizable.ethereum_private_key_hint()
        case .solana:
            R.string.localizable.solana_private_key_hint()
        }
    }
    
    override func detectInput() {
        super.detectInput()
        guard let userID = LoginManager.shared.account?.userID else {
            return
        }
        let input = (inputTextView.text ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, let importedAddresses else {
            wallet = nil
            errorDescriptionLabel.text = nil
            return
        }
        do {
            switch selectedChain.kind {
            case .bitcoin:
                let privateKey: Data
                do {
                    privateKey = try Bitcoin.privateKey(wif: input)
                } catch {
                    let key = if input.hasPrefix("0x") {
                        Data(hexEncodedString: input.dropFirst(2))
                    } else {
                        Data(hexEncodedString: input)
                    }
                    if let key, key.count == Bitcoin.privateKeyLength {
                        privateKey = key
                    } else {
                        throw LoadKeyError.invalidInput
                    }
                }
                let address = try Bitcoin.segwitAddress(privateKey: privateKey)
                let crossCheckAddress = try {
                    let key = if input.hasPrefix("0x") {
                        String(input.dropFirst(2))
                    } else {
                        input
                    }
                    var error: NSError?
                    let address = BlockchainGenerateBitcoinSegwitAddressFromPrivateKey(key, &error)
                    if let error {
                        throw error
                    }
                    return address
                }()
                guard address == crossCheckAddress else {
                    throw LoadKeyError.mismatchedAddress
                }
                if importedAddresses.contains(address) {
                    throw LoadKeyError.alreadyImported
                }
                let encryptedPrivateKey = try EncryptedPrivateKey(
                    privateKey: privateKey,
                    key: encryptionKey
                )
                wallet = try Wallet(
                    privateKey: encryptedPrivateKey,
                    address: .init(
                        destination: address,
                        chainID: ChainID.bitcoin,
                        path: nil,
                        userID: userID
                    ) { message in
                        try Bitcoin.sign(message: message, with: privateKey)
                    }
                )
            case .pearl:
                let privateKey: Data
                do {
                    privateKey = try Pearl.privateKey(wif: input)
                } catch {
                    let key = if input.hasPrefix("0x") {
                        Data(hexEncodedString: input.dropFirst(2))
                    } else {
                        Data(hexEncodedString: input)
                    }
                    if let key, key.count == Pearl.privateKeyLength {
                        privateKey = key
                    } else {
                        throw LoadKeyError.invalidInput
                    }
                }
                let address = try Pearl.address(privateKey: privateKey)
                let crossCheckAddress = try {
                    var error: NSError?
                    let address = BlockchainGeneratePearlAddressFromPrivateKey(privateKey.hexEncodedString(), &error)
                    if let error {
                        throw error
                    }
                    return address
                }()
                guard address == crossCheckAddress else {
                    throw LoadKeyError.mismatchedAddress
                }
                if importedAddresses.contains(address) {
                    throw LoadKeyError.alreadyImported
                }
                let encryptedPrivateKey = try EncryptedPrivateKey(
                    privateKey: privateKey,
                    key: encryptionKey
                )
                wallet = try Wallet(
                    privateKey: encryptedPrivateKey,
                    address: .init(
                        destination: address,
                        chainID: ChainID.pearl,
                        path: nil,
                        userID: userID
                    ) { message in
                        try Pearl.sign(message: message, with: privateKey)
                    }
                )
            case .evm:
                let privateKey = if input.hasPrefix("0x") {
                    Data(hexEncodedString: input.dropFirst(2))
                } else {
                    Data(hexEncodedString: input)
                }
                guard let privateKey, privateKey.count == 32 else {
                    throw LoadKeyError.invalidInput
                }
                let address = try EVM.address(privateKey: privateKey).checksumString
                let crossCheckAddress = try {
                    let key = if input.hasPrefix("0x") {
                        String(input.dropFirst(2))
                    } else {
                        input
                    }
                    var error: NSError?
                    let address = BlockchainGenerateEvmAddressFromPrivateKey(key, &error)
                    if let error {
                        throw error
                    }
                    return address
                }()
                guard address == crossCheckAddress else {
                    throw LoadKeyError.mismatchedAddress
                }
                if importedAddresses.contains(address) {
                    throw LoadKeyError.alreadyImported
                }
                let encryptedPrivateKey = try EncryptedPrivateKey(
                    privateKey: privateKey,
                    key: encryptionKey
                )
                wallet = try Wallet(
                    privateKey: encryptedPrivateKey,
                    address: .init(
                        destination: address,
                        chainID: ChainID.ethereum,
                        path: nil,
                        userID: userID
                    ) { message in
                        try EVM.signPersonalMessage(message, privateKey: privateKey)
                    }
                )
            case .solana:
                let inputData: Data
                if let base58Decoded = Data(base58EncodedString: input) {
                    inputData = base58Decoded
                } else {
                    let hexDecoded = if input.hasPrefix("0x") {
                        Data(hexEncodedString: input.dropFirst(2))
                    } else {
                        Data(hexEncodedString: input)
                    }
                    if let hexDecoded {
                        inputData = hexDecoded
                    } else {
                        throw LoadKeyError.invalidInput
                    }
                }
                
                let privateKey: Data
                let publicKey: String
                switch inputData.count {
                case Solana.privateKeyCount:
                    privateKey = inputData
                    publicKey = try Solana.publicKey(seed: privateKey)
                case Solana.keyPairCount:
                    let publicKeyIndex = inputData.index(inputData.startIndex, offsetBy: 32)
                    privateKey = inputData[inputData.startIndex..<publicKeyIndex]
                    publicKey = inputData[publicKeyIndex...].base58EncodedString()
                    let derivedPublicKey = try Solana.publicKey(seed: privateKey)
                    guard publicKey == derivedPublicKey else {
                        throw LoadKeyError.mismatchedKeyPair
                    }
                default:
                    throw LoadKeyError.invalidLength
                }
                
                if importedAddresses.contains(publicKey) {
                    throw LoadKeyError.alreadyImported
                }
                let encryptedPrivateKey = try EncryptedPrivateKey(
                    privateKey: privateKey,
                    key: encryptionKey
                )
                wallet = try Wallet(
                    privateKey: encryptedPrivateKey,
                    address: .init(
                        destination: publicKey,
                        chainID: ChainID.solana,
                        path: nil,
                        userID: userID
                    ) { message in
                        try Solana.sign(
                            message: message,
                            withPrivateKeyFrom: privateKey,
                            format: .hex
                        )
                    }
                )
            case .tron:
                let privateKey = try Tron.parsePrivateKey(input)
                let address = try Tron.address(privateKey: privateKey)
                if importedAddresses.contains(address) {
                    throw LoadKeyError.alreadyImported
                }
                let encryptedPrivateKey = try EncryptedPrivateKey(
                    privateKey: privateKey,
                    key: encryptionKey
                )
                wallet = try Wallet(
                    privateKey: encryptedPrivateKey,
                    address: .init(
                        destination: address,
                        chainID: ChainID.tron,
                        path: nil,
                        userID: userID
                    ) { (message: String) in
                        try Tron.signMessageV2(message, privateKey: privateKey)
                    }
                )
            }
            errorDescriptionLabel.text = nil
        } catch LoadKeyError.alreadyImported {
            wallet = nil
            errorDescriptionLabel.text = R.string.localizable.wallet_already_added()
        } catch {
            Logger.web3.debug(category: "InputPrivateKey", message: "\(error)")
            wallet = nil
            errorDescriptionLabel.text = R.string.localizable.invalid_format()
        }
    }
    
}
