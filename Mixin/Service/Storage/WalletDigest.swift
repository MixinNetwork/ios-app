import Foundation

final class WalletDigest: Sendable {
    
    // If a classic wallet contains an address with a nil path,
    // it means the wallet was created with an older version,
    // and no explicit name was assigned during its creation.
    // Therefore, it needs to be renamed.
    enum LegacyClassicWalletRenaming {
        
        case notInvolved
        case required
        case done
        
        // A Legacy Address refers to an address with a nil path
        init(wallet: Wallet, hasLegacyAddress: Bool) {
            switch wallet {
            case .privacy, .safe:
                self = .notInvolved
            case .common(let wallet):
                switch wallet.category.knownCase {
                case .classic:
                    self = hasLegacyAddress ? .required : .done
                case .importedMnemonic, .importedPrivateKey, .watchAddress, .none:
                    self = .notInvolved
                }
            }
        }
        
    }
    
    let wallet: Wallet
    let usdBalanceSum: Decimal
    let tokens: [TokenDigest]
    let supportedChainIDs: Set<String>
    let legacyClassicWalletRenaming: LegacyClassicWalletRenaming
    
    init(
        wallet: Wallet,
        tokens: [TokenDigest],
        supportedChainIDs: Set<String>,
        hasLegacyAddress: Bool,
    ) {
        self.wallet = wallet
        self.usdBalanceSum = tokens.reduce(0) { result, digest in
            result + digest.decimalValue
        }
        self.tokens = tokens
        self.supportedChainIDs = supportedChainIDs
        self.legacyClassicWalletRenaming = LegacyClassicWalletRenaming(
            wallet: wallet,
            hasLegacyAddress: hasLegacyAddress
        )
    }
    
}
