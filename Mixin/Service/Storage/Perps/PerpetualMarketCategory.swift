import Foundation
import GRDB
import MixinStorage

struct PerpetualMarketCategory {
    
    let marketID: String
    let category: Int
    
    init(marketID: String, category: Market.DatabaseCategory) {
        self.marketID = marketID
        self.category = category.rawValue
    }
    
}

extension PerpetualMarketCategory: Encodable, DatabaseColumnConvertible {
    
    enum CodingKeys: String, CodingKey {
        case marketID = "market_id"
        case category = "category"
    }
    
}

extension PerpetualMarketCategory: PersistableRecord {
    
    static let databaseTableName = "market_categories"
    
}
