import Foundation

struct PerpetualMarketCandle: Codable {
    
    let marketID: String
    let timeFrame: String
    let items: [Item]
    let updatedAt: String
    
    enum CodingKeys: String, CodingKey {
        case marketID = "market_id"
        case timeFrame = "time_frame"
        case items = "items"
        case updatedAt = "updated_at"
    }
    
}

extension PerpetualMarketCandle {
    
    struct Item: Codable {
        
        let timestamp: Int
        let open: String
        let high: String
        let low: String
        let close: String
        
        enum CodingKeys: String, CodingKey {
            case timestamp = "timestamp"
            case open = "open"
            case high = "high"
            case low = "low"
            case close = "close"
        }
        
    }
    
}
