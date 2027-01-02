import Foundation
import MixinClient

extension MixinTokenItem: ValuableToken, ChangeReportingToken, HideableToken, OnChainToken {
    
    var localizedBalanceWithSymbol: String { localizeBalanceWithSymbol() }
    var localizedUSDChange: String { localizeUSDChange() }
    var localizedUSDPrice: String {
        CurrencyFormatter.localizedString(from: decimalUSDPrice, format: .fiatMoneyPrice, sign: .never)
    }
    
    var chainTag: String? {
        switch chainID {
        case ChainID.bnbSmartChain:
            "BEP-20"
        case ChainID.base:
            "Base"
        case ChainID.lightning:
            "Lightning"
        case assetID:
            nil
        case ChainID.ethereum:
            "ERC-20"
        case ChainID.tron:
            assetKey.allSatisfy(\.isNumber) ? "TRC-10" : "TRC-20"
        case ChainID.eos:
            "EOS"
        case ChainID.polygon:
            "Polygon"
        case ChainID.solana:
            "Solana"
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
        case ChainID.ton:
            "TON"
        default:
            nil
        }
    }
    
}
