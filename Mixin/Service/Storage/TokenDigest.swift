import Foundation
import GRDB
import MixinFoundation

final class TokenDigest: @unchecked Sendable {
    
    let assetID: String
    let symbol: String
    let iconURL: String
    let usdPrice: String
    let balance: String
    
    private(set) lazy var decimalValue: Decimal = {
        let price = Decimal(string: usdPrice, locale: .enUSPOSIX) ?? 0
        let balance = Decimal(string: balance, locale: .enUSPOSIX) ?? 0
        return price * balance
    }()
    
    init(token: Web3Token) {
        self.assetID = token.assetID
        self.symbol = token.symbol
        self.iconURL = token.iconURL
        self.usdPrice = token.usdPrice
        self.balance = token.amount
    }
    
}

extension TokenDigest: Codable {
    
    enum CodingKeys: String, CodingKey {
        case assetID = "asset_id"
        case symbol
        case iconURL = "icon_url"
        case usdPrice = "price_usd"
        case balance
    }
    
}

extension TokenDigest: FetchableRecord {
    
    static let databaseTableName = "tokens"
    
}
