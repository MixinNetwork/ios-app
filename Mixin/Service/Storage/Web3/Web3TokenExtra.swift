import Foundation
import GRDB
import MixinStorage

struct Web3TokenExtra: Sendable {
    
    let walletID: String
    let assetID: String
    let isHidden: Bool
    
}

extension Web3TokenExtra: Codable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case walletID = "wallet_id"
        case assetID = "asset_id"
        case isHidden = "hidden"
    }
    
}

extension Web3TokenExtra: TableRecord, PersistableRecord {
    
    static let databaseTableName = "tokens_extra"
    
}
