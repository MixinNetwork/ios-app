import Foundation
import MixinClient

enum AddressLabel {
    
    case addressBook(String)
    case wallet(Wallet)
    case walletWithoutSecret(Wallet)
    case contact(UserItem)
    
    static func receivingWallet(_ wallet: Web3Wallet, client: MixinClient) async throws -> Self {
        if try await wallet.hasSecret(client: client) {
            return .wallet(.common(wallet))
        } else {
            return .walletWithoutSecret(.common(wallet))
        }
    }
    
    func isFeeWaived() -> Bool {
        switch self {
        case .addressBook, .walletWithoutSecret:
            false
        case .contact, .wallet:
            CrossWalletTransaction.isFeeWaived
        }
    }
    
}
