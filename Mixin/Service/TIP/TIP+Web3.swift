import Foundation
import CryptoKit
import MixinClient
import TIP

// Shared BIP-32 secp256k1 derivation is provided by bitcoin-rust-sdk.
// MARK: - Common Wallet
extension TIP {
    
    enum GenerationError: Swift.Error {
        case noAccount
        case bitcoinMismatched
        case pearlMismatched
        case evmMismatched
        case solanaMismatched
    }
    
    func deriveBitcoinPrivateKey(
        pin: String,
        path: DerivationPath,
    ) async throws -> Data {
        let spendKey = try await spendPriv(pin: pin)
        return try Self.deriveBitcoinPrivateKey(spendKey: spendKey, path: path)
    }
    
    func derivePearlPrivateKey(
        pin: String,
        path: DerivationPath,
    ) async throws -> Data {
        let spendKey = try await spendPriv(pin: pin)
        return try Self.derivePearlPrivateKey(spendKey: spendKey, path: path)
    }
    
    func deriveEthereumPrivateKey(
        pin: String,
        path: DerivationPath,
    ) async throws -> Data {
        let spendKey = try await spendPriv(pin: pin)
        return try Self.deriveEthereumPrivateKey(spendKey: spendKey, path: path)
    }
    
    func deriveSolanaPrivateKey(
        pin: String,
        path: DerivationPath,
    ) async throws -> Data {
        let spendKey = try await spendPriv(pin: pin)
        return try Self.deriveSolanaPrivateKey(spendKey: spendKey, path: path)
    }
    
    func deriveAddresses(
        pin: String,
        index: Int,
    ) async throws -> [CreateSigningWalletRequest.SignedAddress] {
        let userID = client.userID
        let web3Logger = client.logs.web3
        let spendKey = try await spendPriv(pin: pin)
        let hexSpendKey = spendKey.hexEncodedString()
        
        let bitcoinAddress = try {
            let path = try DerivationPath.bitcoin(index: index)
            let privateKey = try TIP.deriveBitcoinPrivateKey(spendKey: spendKey, path: path)
            let destination = try Bitcoin.segwitAddress(privateKey: privateKey)
            let crossCheckDestination = try {
                var error: NSError?
                let address = BlockchainGenerateBitcoinSegwitAddress(hexSpendKey, path.string, &error)
                if let error {
                    throw error
                }
                return address
            }()
            guard destination == crossCheckDestination else {
                web3Logger.error(category: "TIP+Web3", message: "Derive Bitcoin Address: \(destination), \(crossCheckDestination)")
                throw GenerationError.bitcoinMismatched
            }
            return try CreateSigningWalletRequest.SignedAddress(
                destination: destination,
                chainID: ChainID.bitcoin,
                path: path.string,
                userID: userID
            ) { message in
                try Bitcoin.sign(message: message, with: privateKey)
            }
        }()
        
        let pearlAddress = try {
            let path = try DerivationPath.pearl(index: index)
            let privateKey = try TIP.derivePearlPrivateKey(spendKey: spendKey, path: path)
            let destination = try Pearl.address(privateKey: privateKey)
            let crossCheckDestination = try {
                var error: NSError?
                let address = BlockchainGeneratePearlAddress(hexSpendKey, path.string, &error)
                if let error {
                    throw error
                }
                return address
            }()
            guard destination == crossCheckDestination else {
                web3Logger.error(category: "TIP+Web3", message: "Derive Pearl Address: \(destination), \(crossCheckDestination)")
                throw GenerationError.pearlMismatched
            }
            return try CreateSigningWalletRequest.SignedAddress(
                destination: destination,
                chainID: ChainID.pearl,
                path: path.string,
                userID: userID
            ) { message in
                try Pearl.sign(message: message, with: privateKey)
            }
        }()
        
        let evmAddress = try {
            let path = try DerivationPath.evm(index: index)
            let privateKey = try TIP.deriveEthereumPrivateKey(spendKey: spendKey, path: path)
            let destination = try EVM.address(privateKey: privateKey).checksumString
            let crossCheckDestination = try {
                var error: NSError?
                let address = BlockchainGenerateEthereumAddress(hexSpendKey, path.string, &error)
                if let error {
                    throw error
                }
                return address
            }()
            guard destination == crossCheckDestination else {
                web3Logger.error(category: "TIP+Web3", message: "Derive EVM Address: \(destination), \(crossCheckDestination)")
                throw GenerationError.evmMismatched
            }
            return try CreateSigningWalletRequest.SignedAddress(
                destination: destination,
                chainID: ChainID.ethereum,
                path: path.string,
                userID: userID
            ) { message in
                try EVM.signPersonalMessage(message, privateKey: privateKey)
            }
        }()
        
        let solanaAddress = try {
            let path = try DerivationPath.solana(index: index)
            let privateKey = try TIP.deriveSolanaPrivateKey(spendKey: spendKey, path: path)
            let destination = try Solana.publicKey(seed: privateKey)
            let crossCheckDestination = try {
                var error: NSError?
                let address = BlockchainGenerateSolanaAddress(hexSpendKey, path.string, &error)
                if let error {
                    throw error
                }
                return address
            }()
            guard destination == crossCheckDestination else {
                web3Logger.error(category: "TIP+Web3", message: "Derive Solana Address: \(destination), \(crossCheckDestination)")
                throw GenerationError.solanaMismatched
            }
            return try CreateSigningWalletRequest.SignedAddress(
                destination: destination,
                chainID: ChainID.solana,
                path: path.string,
                userID: userID
            ) { message in
                try Solana.sign(
                    message: message,
                    withPrivateKeyFrom: privateKey,
                    format: .hex
                )
            }
        }()
        
        return [bitcoinAddress, pearlAddress, evmAddress, solanaAddress]
    }
    
    func registerDefaultCommonWalletIfNeeded(
        pin: String,
        session: SignedInSession,
    ) async throws {
        let userID = client.userID
        let loginLogger = client.logs.login
        let web3Logger = client.logs.web3
        let remoteWallets = try await session.route.web3.wallets()
        try await session.web3Store.wallets.save(
            wallets: remoteWallets.map(\.wallet),
            addresses: remoteWallets.flatMap(\.addresses),
        )
        let hasCommonWalletRegistered = remoteWallets.contains { response in
            response.wallet.category.knownCase == .classic
        }
        let hasAddressUpdated = remoteWallets.allSatisfy { response in
            let bitcoinAvailable = switch response.bitcoinAvailability {
            case .available, .notInvolved:
                true
            case .unavailable:
                false
            }
            let pearlAvailable = switch response.pearlAvailability {
            case .available, .notInvolved:
                true
            case .unavailable:
                false
            }
            return bitcoinAvailable && pearlAvailable
        }
        if hasCommonWalletRegistered {
            if hasAddressUpdated {
                loginLogger.info(category: "TIP+Web3", message: "All common wallets set up")
            } else {
                loginLogger.info(category: "TIP+Web3", message: "Update wallet addresses")
                struct WalletUpdate {
                    let walletID: String
                    let addresses: [CreateSigningWalletRequest.SignedAddress]
                }
                var updates: [WalletUpdate] = []
                for response in remoteWallets {
                    let hasBitcoinAddress = response.addresses.contains { address in
                        address.chainID == ChainID.bitcoin
                    }
                    let hasPearlAddress = response.addresses.contains { address in
                        address.chainID == ChainID.pearl
                    }
                    if hasBitcoinAddress && hasPearlAddress {
                        continue
                    }
                    
                    let wallet = response.wallet
                    let paths = response.addresses.compactMap(\.path)
                    let index = try SequentialWalletPathGenerator.maxIndex(paths: paths)
                    
                    var newAddresses: [CreateSigningWalletRequest.SignedAddress] = []
                    
                    if !hasBitcoinAddress {
                        let path = try DerivationPath.bitcoin(index: index)
                        let privateKey: Data
                        let destination: String
                        switch wallet.category.knownCase {
                        case .classic:
                            privateKey = try await deriveBitcoinPrivateKey(pin: pin, path: path)
                            destination = try Bitcoin.segwitAddress(privateKey: privateKey)
                            let spendKey = try await spendPriv(pin: pin).hexEncodedString()
                            let crossCheckDestination = try {
                                var error: NSError?
                                let address = BlockchainGenerateBitcoinSegwitAddress(spendKey, path.string, &error)
                                if let error {
                                    throw error
                                }
                                return address
                            }()
                            guard destination == crossCheckDestination else {
                                web3Logger.error(category: "TIP+Web3", message: "Update Bitcoin Address: \(destination), \(crossCheckDestination)")
                                throw GenerationError.bitcoinMismatched
                            }
                        case .importedMnemonic:
                            let encryptedMnemonics = try await client.secrets { store in
                                try store.importedMnemonics(walletID: wallet.walletID)
                            }
                            if let encryptedMnemonics {
                                let key = try await importedWalletEncryptionKey(pin: pin)
                                let mnemonics = try encryptedMnemonics.decrypt(with: key)
                                let derivation = try mnemonics.checkedDerivationForBitcoin(path: path)
                                privateKey = derivation.privateKey
                                destination = derivation.address
                            } else {
                                continue
                            }
                        case .importedPrivateKey, .watchAddress, .none:
                            continue
                        }
                        
                        let address = try CreateSigningWalletRequest.SignedAddress(
                            destination: destination,
                            chainID: ChainID.bitcoin,
                            path: path.string,
                            userID: userID,
                        ) { message in
                            try Bitcoin.sign(message: message, with: privateKey)
                        }
                        newAddresses.append(address)
                    }
                    
                    if !hasPearlAddress {
                        let path = try DerivationPath.pearl(index: index)
                        let privateKey: Data
                        let destination: String
                        switch wallet.category.knownCase {
                        case .classic:
                            privateKey = try await derivePearlPrivateKey(pin: pin, path: path)
                            destination = try Pearl.address(privateKey: privateKey)
                            let spendKey = try await spendPriv(pin: pin).hexEncodedString()
                            let crossCheckDestination = try {
                                var error: NSError?
                                let address = BlockchainGeneratePearlAddress(spendKey, path.string, &error)
                                if let error {
                                    throw error
                                }
                                return address
                            }()
                            guard destination == crossCheckDestination else {
                                web3Logger.error(category: "TIP+Web3", message: "Update Pearl Address: \(destination), \(crossCheckDestination)")
                                throw GenerationError.pearlMismatched
                            }
                        case .importedMnemonic:
                            let encryptedMnemonics = try await client.secrets { store in
                                try store.importedMnemonics(walletID: wallet.walletID)
                            }
                            if let encryptedMnemonics {
                                let key = try await importedWalletEncryptionKey(pin: pin)
                                let mnemonics = try encryptedMnemonics.decrypt(with: key)
                                let derivation = try mnemonics.checkedDerivationForPearl(path: path)
                                privateKey = derivation.privateKey
                                destination = derivation.address
                            } else {
                                continue
                            }
                        case .importedPrivateKey, .watchAddress, .none:
                            continue
                        }
                        
                        let address = try CreateSigningWalletRequest.SignedAddress(
                            destination: destination,
                            chainID: ChainID.pearl,
                            path: path.string,
                            userID: userID,
                        ) { message in
                            try Pearl.sign(message: message, with: privateKey)
                        }
                        newAddresses.append(address)
                    }
                    
                    if !newAddresses.isEmpty {
                        let update = WalletUpdate(walletID: wallet.walletID, addresses: newAddresses)
                        updates.append(update)
                    }
                }
                loginLogger.info(category: "TIP+Web3", message: "Update addresses for: \(updates.map(\.walletID))")
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for update in updates {
                        group.addTask {
                            let addresses = try await session.route.web3.updateWallet(
                                id: update.walletID,
                                appendingAddresses: update.addresses,
                            )
                            try await session.web3Store.addresses.save(addresses: addresses)
                            loginLogger.info(category: "TIP+Web3", message: "\(update.walletID) addresses updated")
                        }
                    }
                    try await group.waitForAll()
                }
            }
        } else {
            loginLogger.info(category: "TIP+Web3", message: "Register default commmon wallet")
            let addresses = try await deriveAddresses(pin: pin, index: 0)
            let request = CreateSigningWalletRequest(
                name: R.string.localizable.common_wallet(),
                category: .classic,
                addresses: addresses,
            )
            let defaultWallet = try await session.route.web3.createWallet(request)
            try await session.web3Store.wallets.save(
                wallets: [defaultWallet.wallet],
                addresses: defaultWallet.addresses,
            )
            loginLogger.info(category: "TIP+Web3", message: "Default common wallet registered")
        }
    }
    
    private static func deriveBitcoinPrivateKey(
        spendKey: Data,
        path: DerivationPath
    ) throws -> Data {
        let masterKey = try ExtendedKey(seed: spendKey, curve: .secp256k1)
        let derivation = try masterKey.deriveUsingSecp256k1(path: path)
        return derivation.key
    }
    
    private static func derivePearlPrivateKey(
        spendKey: Data,
        path: DerivationPath
    ) throws -> Data {
        let masterKey = try ExtendedKey(seed: spendKey, curve: .secp256k1)
        let derivation = try masterKey.deriveUsingSecp256k1(path: path)
        return derivation.key
    }
    
    private static func deriveEthereumPrivateKey(
        spendKey: Data,
        path: DerivationPath
    ) throws -> Data {
        let masterKey = try ExtendedKey(seed: spendKey, curve: .secp256k1)
        let derivation = try masterKey.deriveUsingSecp256k1(path: path)
        return derivation.key
    }
    
    private static func deriveSolanaPrivateKey(
        spendKey: Data,
        path: DerivationPath
    ) throws -> Data {
        let masterKey = try ExtendedKey(seed: spendKey, curve: .secp256k1)
        let derivation = try masterKey.deriveUsingSecp256k1(path: path)
        return derivation.key
    }
    
}

// MARK: - Imported Wallets
extension TIP {
    
    func importedWalletEncryptionKey(pin: String) async throws -> Data {
        let spendKey = try await spendPriv(pin: pin)
        let key = SHA256.hash(data: spendKey)
        return Data(key)
    }
    
}
