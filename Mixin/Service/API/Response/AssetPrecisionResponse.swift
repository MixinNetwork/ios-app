import Foundation

struct AssetPrecisionResponse: Codable {

    let assetId: String
    let chainId: String
    let precision: Int
    
    enum CodingKeys: String, CodingKey {
        case assetId = "asset_id"
        case chainId = "chain_id"
        case precision
    }
    
}
