import Foundation
import GRDB
import MixinClient
import MixinStorage

struct TradeOrder: Sendable {
    
    enum State: String, Sendable {
        
        case created
        case pending
        case success
        case failed
        case cancelling
        case cancelled
        case expired
        
        var isOpen: Bool {
            switch self {
            case .created, .pending, .cancelling:
                true
            case .success, .failed, .cancelled, .expired:
                false
            }
        }
        
    }
    
    enum OrderType: String, Sendable {
        case swap
        case limit
    }
    
    struct Token: Decodable, FetchableRecord, MixinFoundation.Token, Sendable {
        
        enum CodingKeys: String, CodingKey {
            case assetID = "asset_id"
            case name
            case symbol
            case iconURL = "icon_url"
        }
        
        let assetID: String
        let name: String
        let symbol: String
        let iconURL: String
        let chain: Chain?
        
        init(item: MixinTokenItem) {
            self.assetID = item.assetID
            self.name = item.name
            self.symbol = item.symbol
            self.iconURL = item.iconURL
            self.chain = item.chain
        }
        
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.assetID = try container.decode(String.self, forKey: .assetID)
            self.name = try container.decode(String.self, forKey: .name)
            self.symbol = try container.decode(String.self, forKey: .symbol)
            self.iconURL = try container.decode(String.self, forKey: .iconURL)
            self.chain = try? Chain(joinedDecoder: decoder)
        }
        
    }
    
    let orderID: String
    let walletID: String
    let userID: String
    let payAssetID: String
    let receiveAssetID: String
    let payAmount: String
    let receiveAmount: String?
    let payTraceID: String?
    let receiveTraceID: String?
    let state: String
    let createdAt: String
    let orderType: String
    let pendingAmount: String?
    let filledReceiveAmount: String?
    let expectedReceiveAmount: String?
    let expiredAt: String?
    
}

extension TradeOrder: Codable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case orderID = "order_id"
        case walletID = "wallet_id"
        case userID = "user_id"
        case payAssetID = "pay_asset_id"
        case receiveAssetID = "receive_asset_id"
        case payAmount = "pay_amount"
        case receiveAmount = "receive_amount"
        case payTraceID = "pay_trace_id"
        case receiveTraceID = "receive_trace_id"
        case state = "state"
        case createdAt = "created_at"
        case orderType = "order_type"
        case pendingAmount = "pending_amount"
        case filledReceiveAmount = "filled_receive_amount"
        case expectedReceiveAmount = "expected_receive_amount"
        case expiredAt = "expired_at"
    }
    
}

extension TradeOrder: TableRecord, PersistableRecord {
    
    static let databaseTableName = "orders"
    
}
