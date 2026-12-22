import Foundation
import MixinFoundation
import GRDB
import MixinStorage

class PerpetualPosition: Codable, DatabaseColumnConvertible, FetchableRecord, @unchecked Sendable {
    
    enum State: String, Sendable {
        case opening
    }
    
    enum CodingKeys: String, CodingKey {
        case positionID = "position_id"
        case marketID = "market_id"
        case side = "side"
        case quantity = "quantity"
        case entryPrice = "entry_price"
        case margin = "margin"
        case leverage = "leverage"
        case state = "state"
        case markPrice = "mark_price"
        case unrealizedPnL = "unrealized_pnl"
        case roe = "roe"
        case settleAssetID = "settle_asset_id"
        case openPayAmount = "open_pay_amount"
        case openPayAssetID = "open_pay_asset_id"
        case botID = "bot_id"
        case walletID = "wallet_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case takeProfitPrice = "take_profit_price"
        case stopLossPrice = "stop_loss_price"
        case liquidationPrice = "liquidation_price"
        case fundingAmount = "funding_amount"
        case maxDecreaseMargin = "max_decrease_margin"
    }
    
    let positionID: String
    let marketID: String
    let side: String
    let quantity: String // Always positive
    let entryPrice: String
    let margin: String
    let leverage: Int
    let state: UnknownableEnum<State>
    let markPrice: String
    let unrealizedPnL: String
    let roe: String
    let settleAssetID: String
    let openPayAmount: String
    let openPayAssetID: String
    let botID: String
    let walletID: String
    let createdAt: String
    let updatedAt: String
    let takeProfitPrice: String?
    let stopLossPrice: String?
    let liquidationPrice: String?
    let fundingAmount: String
    let maxDecreaseMargin: String
    
    private(set) lazy var decimalMarkPrice = Decimal(string: markPrice, locale: .enUSPOSIX) ?? 0
    private(set) lazy var decimalUnrealizedPnL = Decimal(string: unrealizedPnL, locale: .enUSPOSIX) ?? 0
    private(set) lazy var decimalMaxDecreaseMargin: Decimal = Decimal(string: maxDecreaseMargin, locale: .enUSPOSIX) ?? 0
    private(set) lazy var decimalFundingAmount: Decimal? = {
        if fundingAmount.isEmpty {
            nil
        } else {
            Decimal(string: fundingAmount, locale: .enUSPOSIX)
        }
    }()
    
}

extension PerpetualPosition: TableRecord, PersistableRecord {
    
    static let databaseTableName = "positions"
    
}
