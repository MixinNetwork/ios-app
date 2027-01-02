import Foundation
import MixinClient

extension AssetItem {
    
    var memoLabel: String {
        usesTag ? R.string.localizable.tag() : R.string.localizable.withdrawal_memo()
    }
    
    var localizedBalance: String {
        if let decimalSeparator = Locale.current.decimalSeparator, decimalSeparator != "." {
            balance.replacingOccurrences(of: ".", with: decimalSeparator)
        } else {
            balance
        }
    }
    
    var localizedUsdChange: String {
        let usdChange = changeUsd.doubleValue * 100
        return CurrencyFormatter.localizedString(from: usdChange, format: .fiatMoneyPrecision, sign: .whenNegative)
    }
    
}

extension Asset {
    
    var isBitcoinChain: Bool {
        chainId == ChainID.bitcoin
    }
    
    var isEOSChain: Bool {
        chainId == ChainID.eos
    }
    
    var isERC20: Bool {
        chainId == ChainID.ethereum
    }
    
}

extension AssetItem {
    
    static let xin: AssetItem = {
        let asset = Asset(
            assetId: AssetID.xin,
            type: "asset",
            symbol: "XIN",
            name: "Mixin",
            iconUrl: "https://images.mixin.one/UasWtBZO0TZyLTLCFQjvE_UYekjC7eHCuT_9_52ZpzmCC-X-NPioVegng7Hfx0XmIUavZgz5UL-HIgPCBECc-Ws=s128",
            balance: "0",
            destination: "",
            tag: "",
            priceBtc: "0",
            priceUsd: "0",
            changeUsd: "0",
            chainId: ChainID.ethereum,
            confirmations: 100,
            assetKey: "0xa974c709cfb4566686553a20790685a47aceaa33",
            reserve: "0",
            depositEntries: [],
            withdrawalMemoPossibility: WithdrawalMemoPossibility.negative.rawValue,
        )
        let chain = Chain(
            chainID: asset.chainId,
            name: "Ether",
            symbol: "ETH",
            iconURL: "https://images.mixin.one/zVDjOxNTQvVsA8h2B4ZVxuHoCF3DJszufYKWpd9duXUSbSapoZadC7_13cnWBqg0EmwmRcKGbJaUpA8wFfpgZA=s128",
            threshold: 0,
            withdrawalMemoPossibility: WithdrawalMemoPossibility.negative.rawValue,
        )
        return AssetItem(asset: asset, chain: chain)
    }()
    
    var chainTag: String? {
        if chainId == ChainID.bnbBeaconChain {
            return "BEP-2"
        } else if chainId == ChainID.bnbSmartChain {
            return "BEP-20"
        } else if chainId == ChainID.mvm {
            return "MVM"
        } else if assetId == chainId {
            return nil
        } else {
            switch chainId {
            case ChainID.ethereum:
                return "ERC-20"
            case ChainID.tron:
                return assetKey.allSatisfy(\.isNumber) ? "TRC-10" : "TRC-20"
            case ChainID.eos:
                return "EOS"
            case ChainID.polygon:
                return "Polygon"
            case ChainID.lightning:
                return "Lightning"
            case ChainID.hyperEVM:
                return "HyperEVM"
            default:
                return nil
            }
        }
    }
    
}
