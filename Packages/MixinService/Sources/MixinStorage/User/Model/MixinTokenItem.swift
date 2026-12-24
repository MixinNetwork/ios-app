import Foundation
import GRDB
import MixinFoundation

public struct MixinTokenItem: Decodable, FetchableRecord, Sendable, Token, MaliciousDistinguishable {
    
    public static let itemSQL = """
        SELECT t.asset_id, t.kernel_asset_id, t.symbol, t.name, t.icon_url, t.price_btc, t.price_usd,
            t.chain_id, t.change_usd, t.change_btc, t.dust, t.confirmations, t.asset_key, t.precision,
            t.collection_hash, t.primitive_asset_id, c.icon_url AS chain_icon_url, c.name AS chain_name, c.symbol AS chain_symbol,
            c.threshold AS chain_threshold, c.withdrawal_memo_possibility AS chain_withdrawal_memo_possibility,
            ifnull(te.balance,'0') AS balance, ifnull(te.hidden,FALSE) AS hidden
        FROM tokens t
            LEFT JOIN chains c ON t.chain_id = c.chain_id
            LEFT JOIN tokens_extra te ON t.asset_id = te.asset_id
        """
    
    public static let ordering = "te.balance * t.price_usd DESC, CAST(te.balance AS REAL) DESC, CAST(t.price_usd AS REAL) DESC, t.name ASC, c.name ASC"
    
    public let token: MixinToken
    public let balance: String
    public let isHidden: Bool
    public let chain: Chain?
    
    public var assetID: String { token.assetID }
    public var kernelAssetID: String { token.kernelAssetID }
    public var symbol: String { token.symbol }
    public var name: String { token.name }
    public var iconURL: String { token.iconURL }
    public var btcPrice: String { token.btcPrice }
    public var usdPrice: String { token.usdPrice }
    public var chainID: String { token.chainID }
    public var usdChange: String { token.usdChange }
    public var btcChange: String { token.btcChange }
    public var dust: String { token.dust }
    public var confirmations: Int { token.confirmations }
    public var assetKey: String { token.assetKey }
    public var precision: Int16 { token.precision }
    public var collectionHash: String? { token.collectionHash }
    public var primitiveAssetID: String? { token.primitiveAssetID }
    public var decimalUSDPrice: Decimal { token.decimalUSDPrice }
    public var decimalUSDChange: Decimal { token.decimalUSDChange }
    public var decimalDust: Decimal { token.decimalDust }
    public var decimalBTCPrice: Decimal { token.decimalBTCPrice }
    public var isDisplayable: Bool { token.isDisplayable }
    public var isPrecisionReady: Bool { token.isPrecisionReady }
    public var isNFT: Bool { token.isNFT }
    public var isMalicious: Bool { token.isMalicious }
    
    public var decimalBalance: Decimal { Decimal(string: balance, locale: .enUSPOSIX) ?? 0 }
    public var decimalUSDBalance: Decimal { decimalBalance * decimalUSDPrice }
    
    public init(
        token: MixinToken,
        balance: String,
        isHidden: Bool,
        chain: Chain?,
    ) {
        self.token = token
        self.balance = balance
        self.isHidden = isHidden
        self.chain = chain
    }
    
    public init(from decoder: Decoder) throws {
        enum JoinedCodingKeys: String, CodingKey {
            case balance
            case hidden
        }
        
        let container = try decoder.container(keyedBy: JoinedCodingKeys.self)
        self.balance = try container.decode(String.self, forKey: .balance)
        self.isHidden = try container.decode(Bool.self, forKey: .hidden)
        self.chain = try? Chain(joinedDecoder: decoder)
        self.token = try MixinToken(from: decoder)
    }
    
}
