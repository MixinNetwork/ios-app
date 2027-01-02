import Foundation
import MixinClient

extension Wallet {
    
    func tradingWalletID(userID: String) -> String {
        switch self {
        case .privacy:
            userID
        case .common(let wallet):
            wallet.walletID
        case .safe(let wallet):
            wallet.walletID
        }
    }
    
}
