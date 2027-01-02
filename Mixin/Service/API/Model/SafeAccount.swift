import Foundation

struct SafeAccount: Decodable, Sendable {
    
    enum CodingKeys: String, CodingKey {
        case accountID = "account_id"
        case chainID = "chain_id"
        case name = "name"
        case address = "address"
        case role = "role"
        case assets = "assets"
        case uri = "uri"
        case createdAt = "created_at"
    }
    
    let accountID: String
    let chainID: Int
    let name: String
    let address: String
    let role: String
    let assets: [Asset]
    let uri: String
    let createdAt: String
    
}

extension SafeAccount {
    
    struct Asset: Decodable, Sendable {
        
        enum CodingKeys: String, CodingKey {
            case mixinAssetID = "mixin_asset_id"
            case balance = "balance"
            case usdPrice = "price_usd"
        }
        
        let mixinAssetID: String
        let balance: String
        let usdPrice: String
        
    }
    
}
