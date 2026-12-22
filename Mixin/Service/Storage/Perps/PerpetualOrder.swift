import Foundation
import MixinFoundation
import GRDB
import MixinStorage

class PerpetualOrder: Codable, DatabaseColumnConvertible, FetchableRecord, @unchecked Sendable {
    
    enum CodingKeys: String, CodingKey {
        case orderID = "order_id"
        case positionID = "position_id"
        case marketID = "market_id"
        case side = "side"
        case orderType = "order_type"
        case payAmount = "pay_amount"
        case status = "status"
        case leverage = "leverage"
        case quantity = "quantity"
        case marginAmount = "margin_amount"
        case feeAmount = "fee_amount"
        case entryPrice = "entry_price"
        case closePrice = "close_price"
        case realizedPnL = "realized_pnl"
        case roe = "roe"
        case netRealizedPnL = "net_realized_pnl"
        case netROE = "net_roe"
        case profitShareAmount = "profit_share_amount"
        case closeReason = "close_reason"
        case triggerPrice = "trigger_price"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
    
    enum OrderType: String, Sendable {
        case open
        case increasePosition = "increase_position"
        case increaseMargin = "increase_margin"
        case decreaseMargin = "decrease_margin"
        case close
    }
    
    enum Status: String, Sendable {
        case processing
        case filled
        case rejected
        case closed
    }
    
    let orderID: String
    let positionID: String
    let marketID: String
    let side: String
    let orderType: UnknownableEnum<OrderType>
    let payAmount: String
    let status: UnknownableEnum<Status>
    let leverage: Int
    let quantity: String
    let marginAmount: String
    let feeAmount: String
    let entryPrice: String
    let closePrice: String
    let realizedPnL: String
    let roe: String
    let netRealizedPnL: String
    let netROE: String
    let profitShareAmount: String
    let closeReason: String?
    let triggerPrice: String?
    let createdAt: String
    let updatedAt: String
    
    private(set) lazy var decimalPayAmount = Decimal(string: payAmount, locale: .enUSPOSIX) ?? 0
    private(set) lazy var decimalMarginAmount = Decimal(string: marginAmount, locale: .enUSPOSIX) ?? 0
    private(set) lazy var decimalFeeAmount = Decimal(string: feeAmount, locale: .enUSPOSIX) ?? 0
    
}

extension PerpetualOrder: TableRecord, PersistableRecord {
    
    static let databaseTableName = "perps_orders"
    
}

extension PerpetualOrder {
    
    static var feeFormatStyle: Decimal.FormatStyle.Currency {
        Decimal.FormatStyle.Currency
            .currency(code: "USD")
            .presentation(.narrow)
            .precision(.fractionLength(0...16))
            .rounded(rule: .towardZero)
            .sign(strategy: .never)
    }
    
}
