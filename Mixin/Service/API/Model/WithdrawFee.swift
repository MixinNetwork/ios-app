import Foundation

struct WithdrawFee: Sendable {
    
    let amount: String
    let assetID: String
    let type: String
    
}

extension WithdrawFee: Decodable {
    
    enum CodingKeys: String, CodingKey {
        case amount
        case assetID = "asset_id"
        case type
    }
    
}
