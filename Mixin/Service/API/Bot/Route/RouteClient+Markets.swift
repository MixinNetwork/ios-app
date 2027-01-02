import Foundation
import MixinClient

extension RouteClient {
    
    struct Markets: Sendable {
        
        private let http: BotHTTPClient
        
        init(http: BotHTTPClient) {
            self.http = http
        }
        
        func global() async throws(BotAPIError) -> GlobalMarket {
            try await http.request(
                config: .route,
                method: .get,
                path: "/markets/globals",
                timeoutInterval: nil,
            )
        }
        
        func markets(
            category: Market.RequestCategory,
            topMoversDuration: MarketChangePeriod?,
            limit: Int?,
        ) async throws(BotAPIError) -> [Market] {
            var path = "/markets?category=\(category.rawValue)"
            if let limit {
                path += "&limit=\(limit)"
            }
            if let topMoversDuration {
                assert(category == .topGainers || category == .topLosers)
                switch topMoversDuration {
                case .twentyFourHours:
                    path += "&duration=24H"
                case .sevenDays:
                    path += "&duration=7D"
                }
            }
            return try await http.request(
                config: .route,
                method: .get,
                path: path,
                timeoutInterval: nil,
            )
        }
        
        func market(id: String) async throws(BotAPIError) -> Market {
            try await http.request(
                config: .route,
                method: .get,
                path: "/markets/" + id,
                timeoutInterval: nil,
            )
        }
        
        func markets(ids: [String]) async throws(BotAPIError) -> [Market] {
            try await http.request(
                config: .route,
                method: .post,
                path: "/markets/fetch",
                body: ids,
                timeoutInterval: nil,
            )
        }
        
        func search(keyword: String) async throws(BotAPIError) -> [Market] {
            try await http.request(
                config: .route,
                method: .get,
                path: "/markets/search/" + keyword,
                timeoutInterval: nil,
            )
        }
        
        func favorite(coinID: String) async throws(BotAPIError) {
            let _: HTTPClient.EmptyResponse = try await http.request(
                config: .route,
                method: .post,
                path: "/markets/\(coinID)/favorite",
                timeoutInterval: nil,
            )
        }
        
        func favorite(coinIDs: [String]) async throws(BotAPIError) {
            let _: HTTPClient.EmptyResponse = try await http.request(
                config: .route,
                method: .post,
                path: "/markets/favorites",
                body: coinIDs,
                timeoutInterval: nil,
            )
        }
        
        func unfavorite(coinID: String) async throws(BotAPIError) {
            let _: HTTPClient.EmptyResponse = try await http.request(
                config: .route,
                method: .post,
                path: "/markets/\(coinID)/unfavorite",
                timeoutInterval: nil,
            )
        }
        
        func priceHistory(
            id: String,
            period: PriceHistoryPeriod,
        ) async throws(BotAPIError) -> PriceHistory {
            try await http.request(
                config: .route,
                method: .get,
                path: "/markets/\(id)/price-history?type=\(period.rawValue)",
                timeoutInterval: nil,
            )
        }
        
        func addAlert(
            coinID: String,
            type: MarketAlert.AlertType,
            frequency: MarketAlert.AlertFrequency,
            value: String,
        ) async throws(BotAPIError) -> MarketAlert {
            let parameters = [
                "coin_id": coinID,
                "type": type.rawValue,
                "frequency": frequency.rawValue,
                "value": value,
            ]
            return try await http.request(
                config: .route,
                method: .post,
                path: "/prices/alerts",
                body: parameters,
                timeoutInterval: nil,
            )
        }
        
        func postAlertAction(
            alertID: String,
            action: MarketAlert.Action,
        ) async throws(BotAPIError) {
            let _: HTTPClient.EmptyResponse = try await http.request(
                config: .route,
                method: .post,
                path: "/prices/alerts/\(alertID)",
                body: ["action": action.rawValue],
                timeoutInterval: nil,
            )
        }
        
        func updateAlert(
            _ alert: MarketAlert,
        ) async throws(BotAPIError) -> MarketAlert {
            let parameters = [
                "action": "update",
                "type": alert.type.rawValue,
                "frequency": alert.frequency.rawValue,
                "value": alert.value,
            ]
            return try await http.request(
                config: .route,
                method: .post,
                path: "/prices/alerts/\(alert.alertID)",
                body: parameters,
                timeoutInterval: nil,
            )
        }
        
        func alerts() async throws(BotAPIError) -> [MarketAlert] {
            try await http.request(
                config: .route,
                method: .get,
                path: "/prices/alerts",
                timeoutInterval: nil,
            )
        }
        
    }
    
}
