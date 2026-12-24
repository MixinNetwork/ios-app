import Foundation
import GRDB
import MixinFoundation

public struct MixinToken: DatabaseColumnConvertible, Token, Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "tokens"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let assetID: String
    public let kernelAssetID: String
    public let symbol: String
    public let name: String
    public let iconURL: String
    public let btcPrice: String
    public let usdPrice: String
    public let chainID: String
    public let usdChange: String
    public let btcChange: String
    public let dust: String
    public let confirmations: Int
    public let assetKey: String
    public let precision: Int16
    public let collectionHash: String?
    public let primitiveAssetID: String?
    
    public init(
        assetID: String,
        kernelAssetID: String,
        symbol: String,
        name: String,
        iconURL: String,
        btcPrice: String,
        usdPrice: String,
        chainID: String,
        usdChange: String,
        btcChange: String,
        dust: String,
        confirmations: Int,
        assetKey: String,
        precision: Int16,
        collectionHash: String?,
        primitiveAssetID: String?,
    ) {
        self.assetID = assetID
        self.kernelAssetID = kernelAssetID
        self.symbol = symbol
        self.name = name
        self.iconURL = iconURL
        self.btcPrice = btcPrice
        self.usdPrice = usdPrice
        self.chainID = chainID
        self.usdChange = usdChange
        self.btcChange = btcChange
        self.dust = dust
        self.confirmations = confirmations
        self.assetKey = assetKey
        self.precision = precision
        self.collectionHash = collectionHash
        self.primitiveAssetID = primitiveAssetID
    }
    
    public enum CodingKeys: String, CodingKey {
        case assetID = "asset_id"
        case kernelAssetID = "kernel_asset_id"
        case symbol
        case name
        case iconURL = "icon_url"
        case btcPrice = "price_btc"
        case usdPrice = "price_usd"
        case chainID = "chain_id"
        case usdChange = "change_usd"
        case btcChange = "change_btc"
        case dust
        case confirmations
        case assetKey = "asset_key"
        case precision
        case collectionHash = "collection_hash"
        case primitiveAssetID = "primitive_asset_id"
    }
    
}

extension MixinToken {
    
    public var decimalBTCPrice: Decimal { Decimal(string: btcPrice, locale: .enUSPOSIX) ?? 0 }
    public var decimalUSDPrice: Decimal { Decimal(string: usdPrice, locale: .enUSPOSIX) ?? 0 }
    public var decimalUSDChange: Decimal { Decimal(string: usdChange, locale: .enUSPOSIX) ?? 0 }
    public var decimalDust: Decimal { Decimal(string: dust, locale: .enUSPOSIX) ?? 0 }
    
    public var isDisplayable: Bool {
        primitiveAssetID?.isEmpty ?? true
    }
    
    public var isPrecisionReady: Bool {
        precision != Self.invalidPrecision
    }
    
}

extension MixinToken: MaliciousDistinguishable {
    
    public var isMalicious: Bool {
        false
    }
    
}

extension MixinToken {
    
    public static let internalPrecision: Int16 = 8
    public static let minimalAmount: Decimal = 0.000_000_01
    public static let invalidPrecision: Int16 = -1
    
    public var isNFT: Bool {
        !(collectionHash?.isEmpty ?? true)
    }
    
    public static var transferCanonicalFormatStyle: Decimal.FormatStyle {
        Decimal.FormatStyle.number
            .locale(.enUSPOSIX)
            .grouping(.never)
            .sign(strategy: .never)
            .precision(.fractionLength(0...Int(Self.internalPrecision)))
            .rounded(rule: .towardZero)
    }
    
}
