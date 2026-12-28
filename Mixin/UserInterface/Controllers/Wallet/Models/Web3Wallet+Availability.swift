import Foundation
import MixinServices

extension Web3Wallet {
    
    enum Availability {
        
        case always
        case never
        case afterImportingMnemonics
        case afterImportingPrivateKey(Web3Chain.Kind)
        
        init(
            wallet: Web3Wallet,
            importedSecret: CommonWalletImportedSecret?,
            supportedChainIDs: Set<String>,
        ) {
            self = switch wallet.category.knownCase {
            case .classic:
                    .always
            case .importedMnemonic:
                if importedSecret == nil {
                    .afterImportingMnemonics
                } else {
                    .always
                }
            case .importedPrivateKey:
                if importedSecret == nil {
                    if let kind = Web3Chain.Kind.singleKindWallet(chainIDs: supportedChainIDs) {
                        .afterImportingPrivateKey(kind)
                    } else {
                        .never
                    }
                } else {
                    .always
                }
            case .watchAddress, .none:
                    .never
            }
        }
        
    }
    
    func hasSecret() -> Bool {
        switch category.knownCase {
        case .classic:
            true
        case .importedMnemonic:
            AppGroupKeychain.importedMnemonics(walletID: walletID) != nil
        case .importedPrivateKey:
            AppGroupKeychain.importedPrivateKey(walletID: walletID) != nil
        case .watchAddress, .none:
            false
        }
    }
    
}

extension Web3Wallet {
    
    static func dappConnectionWallet() -> Web3Wallet? {
        if let id = AppGroupUserDefaults.Wallet.dappConnectionWalletID,
           let wallet = Web3WalletDAO.shared.wallet(id: id),
           wallet.hasSecret()
        {
            return wallet
        } else {
            let importedMnemonicWalletIDs = Set(AppGroupKeychain.allImportedMnemonics().keys)
            let importedPrivateKeyWalletIDs = Set(AppGroupKeychain.allImportedPrivateKey().keys)
            let digests = Web3WalletDAO.shared.walletDigests()
            let orderedDigests = WalletDisplayCategory.categorize(digests: digests)[.all] ?? []
            for digest in orderedDigests {
                switch digest.wallet {
                case .common(let wallet):
                    switch wallet.category.knownCase {
                    case .classic:
                        return wallet
                    case .importedMnemonic:
                        if importedMnemonicWalletIDs.contains(wallet.walletID) {
                            return wallet
                        }
                    case .importedPrivateKey:
                        if importedPrivateKeyWalletIDs.contains(wallet.walletID) {
                            return wallet
                        }
                    case .watchAddress, .none:
                        break
                    }
                case .privacy, .safe:
                    break
                }
            }
            return nil
        }
    }
    
    static func dappConnectionWalletAddress(chainID: String) -> Web3Address? {
        if let wallet = dappConnectionWallet() {
            Web3AddressDAO.shared.address(walletID: wallet.walletID, chainID: chainID)
        } else {
            nil
        }
    }
    
}
