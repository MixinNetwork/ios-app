import Foundation
import MixinFoundation
import GRDB
import MixinClient
import MixinStorage

class Web3Token: Codable, Token, ValuableToken, ChangeReportingToken, @unchecked Sendable {
    
    enum AssetKey {
        static let sol = "11111111111111111111111111111111"
        static let wrappedSOL = "So11111111111111111111111111111111111111112"
        static let eth = "0x0000000000000000000000000000000000000000"
    }
    
    enum CodingKeys: String, CodingKey {
        case walletID = "wallet_id"
        case assetID = "asset_id"
        case chainID = "chain_id"
        case assetKey = "asset_key"
        case kernelAssetID = "kernel_asset_id"
        case symbol
        case name
        case precision
        case iconURL = "icon_url"
        case amount
        case usdPrice = "price_usd"
        case usdChange = "change_usd"
        case level
    }
    
    let walletID: String
    let assetID: String
    let chainID: String
    let assetKey: String
    let kernelAssetID: String
    let symbol: String
    let name: String
    let precision: Int16
    let iconURL: String
    let amount: String
    let usdPrice: String
    let usdChange: String
    let level: Int
    
    private(set) lazy var decimalBalance = Decimal(string: amount, locale: .enUSPOSIX) ?? 0
    private(set) lazy var decimalUSDBalance = decimalBalance * decimalUSDPrice
    private(set) lazy var decimalUSDPrice = Decimal(string: usdPrice, locale: .enUSPOSIX) ?? 0
    private(set) lazy var decimalUSDChange = (Decimal(string: usdChange, locale: .enUSPOSIX) ?? 0) / 100
    
    private(set) lazy var localizedUSDChange = localizeUSDChange()
    private(set) lazy var localizedBalanceWithSymbol = localizeBalanceWithSymbol()
    
    var isPrecisionReady: Bool {
        true
    }
    
    var chainTag: String? {
        switch chainID {
        case ChainID.solana:
            "Solana"
        case ChainID.ethereum where assetKey != AssetKey.eth:
            "ERC-20"
        default:
            nil
        }
    }
    
    var canonicalFormatStyle: Decimal.FormatStyle {
        Decimal.FormatStyle.number
            .locale(.enUSPOSIX)
            .grouping(.never)
            .sign(strategy: .never)
            .precision(.fractionLength(0...Int(precision)))
    }
    
    init(
        walletID: String, assetID: String, chainID: String, assetKey: String,
        kernelAssetID: String, symbol: String, name: String, precision: Int16,
        iconURL: String, amount: String, usdPrice: String, usdChange: String,
        level: Int,
    ) {
        self.walletID = walletID
        self.assetID = assetID
        self.chainID = chainID
        self.assetKey = assetKey
        self.kernelAssetID = kernelAssetID
        self.symbol = symbol
        self.name = name
        self.precision = precision
        self.iconURL = iconURL
        self.amount = amount
        self.usdPrice = usdPrice
        self.usdChange = usdChange
        self.level = level
    }
    
    init(
        token: Web3Token,
        replacingAmountWith arbitraryAmount: String
    ) {
        self.walletID = token.walletID
        self.assetID = token.assetID
        self.chainID = token.chainID
        self.assetKey = token.assetKey
        self.kernelAssetID = token.kernelAssetID
        self.symbol = token.symbol
        self.name = token.name
        self.precision = token.precision
        self.iconURL = token.iconURL
        self.amount = arbitraryAmount
        self.usdPrice = token.usdPrice
        self.usdChange = token.usdChange
        self.level = token.level
    }
    
    init(
        token: Web3Token,
        replacingWalletID walletID: String,
        amount: String,
        usdPrice: String,
    ) {
        self.walletID = walletID
        self.assetID = token.assetID
        self.chainID = token.chainID
        self.assetKey = token.assetKey
        self.kernelAssetID = token.kernelAssetID
        self.symbol = token.symbol
        self.name = token.name
        self.precision = token.precision
        self.iconURL = token.iconURL
        self.amount = amount
        self.usdPrice = usdPrice
        self.usdChange = token.usdChange
        self.level = token.level
    }
    
    func nativeAmount(decimalAmount: Decimal) -> NSDecimalNumber? {
        let decimalAmountNumber = decimalAmount as NSDecimalNumber
        let nativeAmount = decimalAmountNumber.multiplying(byPowerOf10: precision)
        let isNativeAmountIntegral = nativeAmount == nativeAmount.rounding(accordingToBehavior: NSDecimalNumberHandler.extractIntegralPart)
        return isNativeAmountIntegral ? nativeAmount : nil
    }
    
}

extension Web3Token: TableRecord, PersistableRecord, FetchableRecord, DatabaseColumnConvertible {
    
    static let databaseTableName = "tokens"
    
}

extension Web3Token: MaliciousDistinguishable {
    
    var isMalicious: Bool {
        level <= Web3Reputation.Level.spam.rawValue
    }
    
}
