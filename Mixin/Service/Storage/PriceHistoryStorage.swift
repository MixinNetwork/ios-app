import Foundation
import GRDB
import MixinStorage

struct PriceHistoryStorage {
    
    let coinID: String
    let period: PriceHistoryPeriod
    let data: String
    let updateAt: String
    
    init(coinID: String, period: PriceHistoryPeriod, data: String, updateAt: String) {
        self.coinID = coinID
        self.period = period
        self.data = data
        self.updateAt = updateAt
    }
    
}

extension PriceHistoryStorage: Codable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case coinID = "coin_id"
        case period = "type"
        case data = "data"
        case updateAt = "updated_at"
    }
    
}

extension PriceHistoryStorage: TableRecord, PersistableRecord {
    
    static let databaseTableName = "history_prices"
    
}
