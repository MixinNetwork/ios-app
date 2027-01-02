import Foundation
import GRDB

struct AppToken {
    
    let assetID: String
    let balance: String
    let chainID: String
    let symbol: String
    let name: String
    let iconURL: String
    
}

extension AppToken: Codable, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case assetID = "asset_id"
        case balance
        case chainID = "chain_id"
        case symbol
        case name
        case iconURL = "icon_url"
    }
    
}
