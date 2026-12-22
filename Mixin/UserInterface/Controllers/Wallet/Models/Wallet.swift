import Foundation
import MixinClient

enum Wallet: Sendable {
    case privacy
    case common(Web3Wallet)
    case safe(SafeWallet)
}

extension Wallet: Equatable {
    
    static func == (lhs: Wallet, rhs: Wallet) -> Bool {
        switch (lhs, rhs) {
        case (.privacy, .privacy):
            true
        case let (.common(l), .common(r)):
            l.walletID == r.walletID
        default:
            false
        }
    }
    
}

extension Wallet: CustomDebugStringConvertible {
    
    var debugDescription: String {
        switch self {
        case .privacy:
            "PrivacyWallet"
        case .common(let wallet):
            "CommonWallet \(wallet.name)"
        case .safe(let wallet):
            "SafeWallet \(wallet.name)"
        }
    }
    
}

extension Wallet {
    
    enum Identifier: RawRepresentable, Sendable {
        
        case privacy
        case common(id: String)
        case safe(id: String)
        
        init?(rawValue: String) {
            switch rawValue.first {
            case "p":
                self = .privacy
            case "c":
                let id = String(rawValue.dropFirst())
                self = .common(id: id)
            default:
                return nil
            }
        }
        
        var rawValue: String {
            switch self {
            case .privacy:
                "p"
            case .common(let id):
                "c" + id
            case .safe(let id):
                "s" + id
            }
        }
        
    }
    
    var identifier: Identifier {
        switch self {
        case .privacy:
                .privacy
        case .common(let wallet):
                .common(id: wallet.walletID)
        case .safe(let wallet):
                .safe(id: wallet.walletID)
        }
    }
    
}
