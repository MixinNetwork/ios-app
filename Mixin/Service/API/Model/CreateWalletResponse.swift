import Foundation
import MixinServices

struct CreateWalletResponse: Codable {
    
    enum BitcoinAvailability {
        case notInvolved
        case available
        case unavailable
    }
    
    enum PearlAvailability {
        case notInvolved
        case available
        case unavailable
    }
    
    enum TronAvailability {
        case notInvolved
        case available
        case unavailable
    }
    
    let wallet: Web3Wallet
    let addresses: [Web3Address]
    
    var bitcoinAvailability: BitcoinAvailability {
        switch wallet.category.knownCase {
        case .classic, .importedMnemonic:
            let hasBitcoinAddress = addresses.contains { address in
                address.chainID == ChainID.bitcoin
            }
            return hasBitcoinAddress ? .available : .unavailable
        case .importedPrivateKey, .watchAddress, .none:
            return .notInvolved
        }
    }
    
    var pearlAvailability: PearlAvailability {
        switch wallet.category.knownCase {
        case .classic, .importedMnemonic:
            let hasPearlAddress = addresses.contains { address in
                address.chainID == ChainID.pearl
            }
            return hasPearlAddress ? .available : .unavailable
        case .importedPrivateKey, .watchAddress, .none:
            return .notInvolved
        }
    }
    
    var tronAvailability: TronAvailability {
        switch wallet.category.knownCase {
        case .classic, .importedMnemonic:
            let hasTronAddress = addresses.contains { address in
                address.chainID == ChainID.tron
            }
            return hasTronAddress ? .available : .unavailable
        case .importedPrivateKey, .watchAddress, .none:
            return .notInvolved
        }
    }
    
    init(from decoder: any Decoder) throws {
        self.wallet = try Web3Wallet(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.addresses = try container.decode([Web3Address].self, forKey: .addresses)
    }
    
}
