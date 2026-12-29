import Foundation
import OrderedCollections
import MixinServices

struct WatchingAddresses {
    
    let addresses: OrderedDictionary<Web3Chain.Kind, String>
    let prettyFormatted: String
    
    init(addresses: [Web3Address]) {
        var bitcoinAddress: String?
        var pearlAddress: String?
        var evmAddress: String?
        var solanaAddress: String?
        var tronAddress: String?
        for address in addresses {
            guard let chain = Web3Chain.chain(chainID: address.chainID) else {
                continue
            }
            switch chain.kind {
            case .bitcoin:
                if bitcoinAddress == nil {
                    bitcoinAddress = address.destination
                }
            case .pearl:
                if pearlAddress == nil {
                    pearlAddress = address.destination
                }
            case .evm:
                if evmAddress == nil {
                    evmAddress = address.destination
                }
            case .solana:
                if solanaAddress == nil {
                    solanaAddress = address.destination
                }
            case .tron:
                if tronAddress == nil {
                    tronAddress = address.destination
                }
            }
            if bitcoinAddress != nil && pearlAddress != nil && evmAddress != nil && solanaAddress != nil && tronAddress != nil {
                break
            }
        }
        
        var orderedAddresses: OrderedDictionary<Web3Chain.Kind, String> = [:]
        if let bitcoinAddress {
            orderedAddresses[.bitcoin] = bitcoinAddress
        }
        if let pearlAddress {
            orderedAddresses[.pearl] = pearlAddress
        }
        if let evmAddress {
            orderedAddresses[.evm] = evmAddress
        }
        if let solanaAddress {
            orderedAddresses[.solana] = solanaAddress
        }
        if let tronAddress {
            orderedAddresses[.tron] = tronAddress
        }
        
        self.addresses = orderedAddresses
        self.prettyFormatted = orderedAddresses
            .values
            .map { destination in
                TextTruncation.truncateMiddle(string: destination, prefixCount: 6, suffixCount: 4)
            }
            .joined(separator: ", ")
    }
    
}
