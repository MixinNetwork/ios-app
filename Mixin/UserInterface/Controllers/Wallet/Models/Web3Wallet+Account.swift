import Foundation
import MixinClient

extension Web3Wallet {
    
    enum DerivationError: Error {
        case unknownCategory
        case invalidCategory
        case missingDerivationPath
        case missingPrivateKey
    }
    
    func bitcoinPrivateKey(session: SignedInSession, pin: String, address: Web3Address) async throws -> Data {
        let tip = session.tip
        switch category.knownCase {
        case .classic:
            let path = if let string = address.path {
                try DerivationPath(string: string)
            } else {
                try DerivationPath.bitcoin(index: 0)
            }
            return try await tip.deriveBitcoinPrivateKey(pin: pin, path: path)
        case .importedMnemonic:
            guard let pathString = address.path else {
                throw DerivationError.missingDerivationPath
            }
            let path = try DerivationPath(string: pathString)
            let encryptedMnemonics = try await session.client.secrets { [walletID] store in
                try store.importedMnemonics(walletID: walletID)
            }
            guard let encryptedMnemonics else {
                throw DerivationError.missingPrivateKey
            }
            let key = try await tip.importedWalletEncryptionKey(pin: pin)
            let mnemonics = try encryptedMnemonics.decrypt(with: key)
            return try mnemonics.checkedDerivationForBitcoin(path: path).privateKey
        case .importedPrivateKey:
            let encryptedPrivateKey = try await session.client.secrets { [walletID] store in
                try store.importedPrivateKey(walletID: walletID)
            }
            guard let encryptedPrivateKey else {
                throw DerivationError.missingPrivateKey
            }
            let key = try await tip.importedWalletEncryptionKey(pin: pin)
            return try encryptedPrivateKey.decrypt(with: key)
        case .watchAddress:
            throw DerivationError.invalidCategory
        case .none:
            throw DerivationError.unknownCategory
        }
    }
    
    func pearlPrivateKey(session: SignedInSession, pin: String, address: Web3Address) async throws -> Data {
        let tip = session.tip
        switch category.knownCase {
        case .classic:
            let path = if let string = address.path {
                try DerivationPath(string: string)
            } else {
                try DerivationPath.pearl(index: 0)
            }
            return try await tip.derivePearlPrivateKey(pin: pin, path: path)
        case .importedMnemonic:
            guard let pathString = address.path else {
                throw DerivationError.missingDerivationPath
            }
            let path = try DerivationPath(string: pathString)
            let encryptedMnemonics = try await session.client.secrets { [walletID] store in
                try store.importedMnemonics(walletID: walletID)
            }
            guard let encryptedMnemonics else {
                throw DerivationError.missingPrivateKey
            }
            let key = try await tip.importedWalletEncryptionKey(pin: pin)
            let mnemonics = try encryptedMnemonics.decrypt(with: key)
            return try mnemonics.checkedDerivationForPearl(path: path).privateKey
        case .importedPrivateKey:
            let encryptedPrivateKey = try await session.client.secrets { [walletID] store in
                try store.importedPrivateKey(walletID: walletID)
            }
            guard let encryptedPrivateKey else {
                throw DerivationError.missingPrivateKey
            }
            let key = try await tip.importedWalletEncryptionKey(pin: pin)
            return try encryptedPrivateKey.decrypt(with: key)
        case .watchAddress:
            throw DerivationError.invalidCategory
        case .none:
            throw DerivationError.unknownCategory
        }
    }
    
    func evmPrivateKey(session: SignedInSession, pin: String, address: Web3Address) async throws -> Data {
        let privateKey: Data
        let tip = session.tip
        switch category.knownCase {
        case .classic:
            let path = if let string = address.path {
                try DerivationPath(string: string)
            } else {
                try DerivationPath.evm(index: 0)
            }
            privateKey = try await tip.deriveEthereumPrivateKey(pin: pin, path: path)
        case .importedMnemonic:
            guard let pathString = address.path else {
                throw DerivationError.missingDerivationPath
            }
            let path = try DerivationPath(string: pathString)
            let encryptedMnemonics = try await session.client.secrets { [walletID] store in
                try store.importedMnemonics(walletID: walletID)
            }
            guard let encryptedMnemonics else {
                throw DerivationError.missingPrivateKey
            }
            let key = try await tip.importedWalletEncryptionKey(pin: pin)
            let mnemonics = try encryptedMnemonics.decrypt(with: key)
            privateKey = try mnemonics.checkedDerivationForEVM(path: path).privateKey
        case .importedPrivateKey:
            let encryptedPrivateKey = try await session.client.secrets { [walletID] store in
                try store.importedPrivateKey(walletID: walletID)
            }
            guard let encryptedPrivateKey else {
                throw DerivationError.missingPrivateKey
            }
            let key = try await tip.importedWalletEncryptionKey(pin: pin)
            privateKey = try encryptedPrivateKey.decrypt(with: key)
        case .watchAddress:
            throw DerivationError.invalidCategory
        case .none:
            throw DerivationError.unknownCategory
        }
        return privateKey
    }
    
    func solanaPrivateKey(session: SignedInSession, pin: String, address: Web3Address) async throws -> Data {
        let tip = session.tip
        switch category.knownCase {
        case .classic:
            let path = if let string = address.path {
                try DerivationPath(string: string)
            } else {
                try DerivationPath.solana(index: 0)
            }
            return try await tip.deriveSolanaPrivateKey(pin: pin, path: path)
        case .importedMnemonic:
            guard let pathString = address.path else {
                throw DerivationError.missingDerivationPath
            }
            let path = try DerivationPath(string: pathString)
            let encryptedMnemonics = try await session.client.secrets { [walletID] store in
                try store.importedMnemonics(walletID: walletID)
            }
            guard let encryptedMnemonics else {
                throw DerivationError.missingPrivateKey
            }
            let key = try await tip.importedWalletEncryptionKey(pin: pin)
            let mnemonics = try encryptedMnemonics.decrypt(with: key)
            return try mnemonics.checkedDerivationForSolana(path: path).privateKey
        case .importedPrivateKey:
            let encryptedPrivateKey = try await session.client.secrets { [walletID] store in
                try store.importedPrivateKey(walletID: walletID)
            }
            guard let encryptedPrivateKey else {
                throw DerivationError.missingPrivateKey
            }
            let key = try await tip.importedWalletEncryptionKey(pin: pin)
            return try encryptedPrivateKey.decrypt(with: key)
        case .watchAddress:
            throw DerivationError.invalidCategory
        case .none:
            throw DerivationError.unknownCategory
        }
    }
    
}
