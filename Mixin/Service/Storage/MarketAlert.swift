import Foundation
import GRDB
import MixinStorage

struct MarketAlert {
    
    let alertID: String
    let coinID: String
    let type: AlertType
    let frequency: AlertFrequency
    var status: Status
    let value: String
    let createdAt: String
    
    func replacing(type: AlertType, frequency: AlertFrequency, value: String) -> MarketAlert {
        MarketAlert(
            alertID: alertID,
            coinID: coinID,
            type: type,
            frequency: frequency,
            status: status,
            value: value,
            createdAt: createdAt
        )
    }
    
}

extension MarketAlert {
    
    enum AlertDisplayType {
        case increasing
        case decreasing
        case constant
    }
    
    enum AlertValueType {
        case absolute
        case percentage
    }
    
    enum AlertType: String, CaseIterable, Codable {
        
        case priceReached = "price_reached"
        case priceIncreased = "price_increased"
        case priceDecreased = "price_decreased"
        case percentageIncreased = "percentage_increased"
        case percentageDecreased = "percentage_decreased"
        
        var displayType: AlertDisplayType {
            switch self {
            case .priceReached:
                    .constant
            case .priceIncreased, .percentageIncreased:
                    .increasing
            case .priceDecreased, .percentageDecreased:
                    .decreasing
            }
        }
        
        var valueType: AlertValueType {
            switch self {
            case .priceReached, .priceIncreased, .priceDecreased:
                    .absolute
            case .percentageIncreased, .percentageDecreased:
                    .percentage
            }
        }
        
    }
    
    enum AlertFrequency: String, CaseIterable, Codable {
        case once
        case daily
        case every
    }
    
    enum Status: String, Codable {
        case running
        case paused
    }
    
}

extension MarketAlert: Codable, PersistableRecord, DatabaseColumnConvertible {
    
    enum CodingKeys: String, CodingKey {
        case alertID = "alert_id"
        case coinID = "coin_id"
        case type = "type"
        case frequency = "frequency"
        case status = "status"
        case value = "value"
        case createdAt = "created_at"
    }
    
}

extension MarketAlert: TableRecord, FetchableRecord {
    
    static let databaseTableName = "market_alerts"
    
}
