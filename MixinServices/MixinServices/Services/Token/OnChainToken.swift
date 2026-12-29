import Foundation

public protocol OnChainToken: Token {
    
    var chainID: String { get }
    var assetKey: String { get }
    var precision: Int16 { get }
    
    // The `precision` could be invalid due to historical reasons
    var isPrecisionReady: Bool { get }
    
    var chain: Chain? { get }
    var chainTag: String? { get }
    
}

extension OnChainToken {
    
    public var isEOSChain: Bool {
        chainID == ChainID.eos
    }
    
    public var isERC20: Bool {
        chainID == ChainID.ethereum
    }
    
    public var memoPossibility: WithdrawalMemoPossibility {
        WithdrawalMemoPossibility(rawValue: chain?.withdrawalMemoPossibility) ?? .possible
    }
    
    public var tronTokenType: TronTokenType? {
        TronTokenType.resolve(assetID: assetID, chainID: chainID, assetKey: assetKey)
    }
    
    public var isTronTransferSupported: Bool {
        guard chainID == ChainID.tron else {
            return true
        }
        return switch tronTokenType {
        case .nativeTRX, .trc20:
            true
        case .trc10, .none:
            false
        }
    }
    
    public var depositNetworkName: String? {
        switch chainID {
        case ChainID.ethereum:
            "Ethereum (ERC-20)"
        case ChainID.avalancheXChain:
            "Avalanche X-Chain"
        case ChainID.bnbBeaconChain:
            "BNB Beacon Chain (BEP-2)"
        case ChainID.bnbSmartChain:
            "BNB Smart Chain (BEP-20)"
        case ChainID.tron:
            switch tronTokenType {
            case .trc10:
                "TRON (TRC-10)"
            case .trc20:
                "TRON (TRC-20)"
            case .nativeTRX, .none:
                chain?.name ?? "TRON"
            }
        case ChainID.bitShares:
            "BitShares"
        case ChainID.opMainnet:
            "Optimism"
        case ChainID.arbitrumOne:
            "Arbitrum"
        case ChainID.hyperEVM:
            "HyperEVM"
        case ChainID.xLayer:
            "X Layer"
        case ChainID.robinhood:
            "Robinhood"
        case ChainID.arc:
            "Arc"
        default:
            chain?.name
        }
    }
    
    public var positionalValue: Decimal? {
        guard isPrecisionReady else {
            return nil
        }
        return Decimal(sign: .plus, exponent: Int(precision), significand: 1)
    }
    
}
