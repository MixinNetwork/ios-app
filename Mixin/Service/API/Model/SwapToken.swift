import Foundation
import MixinFoundation
import MixinClient

class SwapToken: Token {
    
    let address: String
    let assetID: String
    let decimals: Int
    let name: String
    let symbol: String
    let iconURL: String
    let category: Category?
    let chain: Chain
    
    var codable: Codable {
        Codable(
            address: address,
            assetID: assetID,
            decimals: decimals,
            name: name,
            symbol: symbol,
            iconURL: iconURL,
            category: category,
            chain: chain
        )
    }
    
    init(
        address: String, assetID: String, decimals: Int,
        name: String, symbol: String, iconURL: String,
        category: Category?, chain: SwapToken.Chain,
    ) {
        self.address = address
        self.assetID = assetID
        self.decimals = decimals
        self.name = name
        self.symbol = symbol
        self.iconURL = iconURL
        self.category = category
        self.chain = chain
    }
    
    func canonicalFormatStyle(source: RouteTokenSource) -> Decimal.FormatStyle {
        var style = Decimal.FormatStyle.number
            .locale(.enUSPOSIX)
            .grouping(.never)
            .sign(strategy: .never)
            .rounded(rule: .towardZero)
        switch source {
        case .mixin, .other:
            style = style.precision(
                .fractionLength(0...Int(MixinToken.internalPrecision))
            )
        case .web3:
            style = style.precision(
                .fractionLength(0...decimals)
            )
        }
        return style
    }
    
}

extension SwapToken {
    
    var chainTag: String? {
        switch chain.chainID {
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
            // To determine whether the chain is TRC-10 or TRC-20, the `asset_key` is required.
            // Currently, the Swap functionality does not support TRC-10 tokens, so we will handle this case simply.
            "TRC-20"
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

extension SwapToken {
    
    enum Category: String {
        case stock = "stock"
    }
    
    struct Chain: Swift.Codable {
        
        enum CodingKeys: String, CodingKey {
            case chainID = "chainId"
            case name
            case symbol
            case icon
        }
        
        let chainID: String?
        let name: String
        let symbol: String
        let icon: String
        
        var iconURL: URL? {
            URL(string: icon)
        }
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let id = try container.decodeIfPresent(String.self, forKey: .chainID), !id.isEmpty {
                self.chainID = id
            } else {
                self.chainID = nil
            }
            self.name = try container.decode(String.self, forKey: .name)
            self.symbol = try container.decode(String.self, forKey: .symbol)
            self.icon = try container.decode(String.self, forKey: .icon)
        }
        
        init(chainID: String?, name: String, symbol: String, icon: String) {
            self.chainID = chainID
            self.name = name
            self.symbol = symbol
            self.icon = icon
        }
        
    }
    
    final class Codable: SwapToken, Swift.Codable {
        
        enum CodingKeys: String, CodingKey {
            case address
            case assetID = "assetId"
            case decimals
            case name
            case symbol
            case iconURL = "icon"
            case category
            case chain
        }
        
        override init(
            address: String, assetID: String, decimals: Int, name: String,
            symbol: String, iconURL: String, category: Category?,
            chain: SwapToken.Chain,
        ) {
            super.init(
                address: address,
                assetID: assetID,
                decimals: decimals,
                name: name,
                symbol: symbol,
                iconURL: iconURL,
                category: category,
                chain: chain
            )
        }
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let categoryValue = try container.decodeIfPresent(String.self, forKey: .category)
            let category: Category? = if let categoryValue {
                Category(rawValue: categoryValue)
            } else {
                nil
            }
            super.init(
                address: try container.decode(String.self, forKey: .address),
                assetID: try container.decode(String.self, forKey: .assetID),
                decimals: try container.decode(Int.self, forKey: .decimals),
                name: try container.decode(String.self, forKey: .name),
                symbol: try container.decode(String.self, forKey: .symbol),
                iconURL: try container.decode(String.self, forKey: .iconURL),
                category: category,
                chain: try container.decode(Chain.self, forKey: .chain)
            )
        }
        
        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(address, forKey: .address)
            try container.encode(assetID, forKey: .assetID)
            try container.encode(decimals, forKey: .decimals)
            try container.encode(name, forKey: .name)
            try container.encode(symbol, forKey: .symbol)
            try container.encode(iconURL, forKey: .iconURL)
            try container.encode(category?.rawValue, forKey: .category)
            try container.encode(chain, forKey: .chain)
        }
        
    }
    
}
