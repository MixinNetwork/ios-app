import Foundation
import MixinClient

extension RouteClient {
    
    struct Perps: Sendable {
        
        enum AutoClosingPrice: Sendable {
            
            case delete
            case value(String)
            
            func asParameter() -> String {
                switch self {
                case .delete:
                    ""
                case let .value(value):
                    value
                }
            }
            
        }
        
        enum LiquidationPriceAction: Sendable {
            case open(marketID: String, side: PerpetualOrderSide, leverage: Int)
            case increasePosition(positionID: String)
            case increaseMargin(positionID: String)
            case decreaseMargin(positionID: String)
        }
        
        private let http: BotHTTPClient
        private let logger: MixinLogger
        
        init(
            http: BotHTTPClient,
            logger: MixinLogger,
        ) {
            self.http = http
            self.logger = logger
        }
        
        func markets(
            category: PerpetualMarket.RequestCategory,
        ) async throws(BotAPIError) -> [PerpetualMarket] {
            try await http.request(
                config: .route,
                method: .get,
                path: "/perps/markets?category=\(category.rawValue)",
                timeoutInterval: nil,
            )
        }
        
        func market(
            marketID: String,
        ) async throws(BotAPIError) -> PerpetualMarket {
            try await http.request(
                config: .route,
                method: .get,
                path: "/perps/markets/" + marketID,
                timeoutInterval: nil,
            )
        }
        
        func favoriteMarket(
            marketID: String,
        ) async throws(BotAPIError) {
            let _: HTTPClient.EmptyResponse = try await http.request(
                config: .route,
                method: .post,
                path: "/perps/markets/\(marketID)/favorite",
                timeoutInterval: nil,
            )
        }
        
        func favoriteMarkets(
            marketIDs: [String],
        ) async throws(BotAPIError) {
            let _: HTTPClient.EmptyResponse = try await http.request(
                config: .route,
                method: .post,
                path: "/perps/markets/favorites",
                body: marketIDs,
                timeoutInterval: nil,
            )
        }
        
        func unfavoriteMarket(
            marketID: String,
        ) async throws(BotAPIError) {
            let _: HTTPClient.EmptyResponse = try await http.request(
                config: .route,
                method: .post,
                path: "/perps/markets/\(marketID)/unfavorite",
                timeoutInterval: nil,
            )
        }
        
        func candles(
            marketID: String,
            timeFrame: PerpetualTimeFrame,
        ) async throws(BotAPIError) -> PerpetualMarketCandle {
            try await http.request(
                config: .route,
                method: .get,
                path: "/perps/markets/candles?market_id=\(marketID)&time_frame=\(timeFrame.rawValue)",
                timeoutInterval: nil,
            )
        }
        
        func acceptedOrderAssets() async throws(BotAPIError) -> [String] {
            try await http.request(
                config: .route,
                method: .get,
                path: "/perps/orders/accepted-assets",
                timeoutInterval: nil,
            )
        }
        
        func openOrder(
            orderRequest: OpenPerpetualOrderRequest,
        ) async throws(BotAPIError) -> OpenPerpetualOrderResponse {
            try await http.request(
                config: .route,
                method: .post,
                path: "/perps/orders/open",
                body: orderRequest,
                timeoutInterval: nil,
            )
        }
        
        func updateTPSL(
            positionID: String,
            takeProfitPrice: AutoClosingPrice?,
            stopLossPrice: AutoClosingPrice?,
        ) async throws(BotAPIError) -> PerpetualPosition {
            var parameters = ["position_id": positionID]
            parameters["take_profit_price"] = takeProfitPrice?.asParameter()
            parameters["stop_loss_price"] = stopLossPrice?.asParameter()
            return try await http.request(
                config: .route,
                method: .post,
                path: "/perps/positions/tpsl",
                body: parameters,
                timeoutInterval: nil,
            )
        }
        
        func increaseMargin(
            positionID: String,
            assetID: String,
            amount: String,
            destination: String?,
        ) async throws(BotAPIError) -> OpenPerpetualOrderResponse {
            var parameters = [
                "type": "increase",
                "asset_id": assetID,
                "amount": amount,
            ]
            if let destination {
                parameters["destination"] = destination
            }
            return try await http.request(
                config: .route,
                method: .post,
                path: "/perps/positions/\(positionID)/margin",
                body: parameters,
                timeoutInterval: nil,
            )
        }
        
        func decreaseMargin(
            positionID: String,
            amount: String,
        ) async throws(BotAPIError) {
            let _: HTTPClient.EmptyResponse = try await http.request(
                config: .route,
                method: .post,
                path: "/perps/positions/\(positionID)/margin",
                body: [
                    "type": "decrease",
                    "amount": amount,
                ],
                timeoutInterval: nil,
            )
        }
        
        func increasePosition(
            positionID: String,
            assetID: String,
            amount: String,
            destination: String?,
            leaderPositionID: String?,
        ) async throws(BotAPIError) -> OpenPerpetualOrderResponse {
            var parameters = [
                "asset_id": assetID,
                "amount": amount,
            ]
            if let destination {
                parameters["destination"] = destination
            }
            if let leaderPositionID {
                parameters["leader_position_id"] = leaderPositionID
            }
            return try await http.request(
                config: .route,
                method: .post,
                path: "/perps/positions/\(positionID)/increase",
                body: parameters,
                timeoutInterval: nil,
            )
        }
        
        func closeOrder(
            positionID: String,
            quantity: String,
        ) async throws(BotAPIError) -> ClosePerpetualOrderResponse {
            try await http.request(
                config: .route,
                method: .post,
                path: "/perps/orders/close",
                body: [
                    "position_id": positionID,
                    "quantity": quantity,
                ],
                timeoutInterval: nil,
            )
        }
        
        func positions(
            walletID: String,
        ) async throws(BotAPIError) -> [PerpetualPosition] {
            try await http.request(
                config: .route,
                method: .get,
                path: "/perps/positions?wallet_id=\(walletID)",
                timeoutInterval: nil,
            )
        }
        
        func orders(
            walletID: String,
            offset: String?,
            limit: Int,
        ) async throws(BotAPIError) -> [PerpetualOrder] {
            var path = "/perps/orders?wallet_id=\(walletID)&limit=\(limit)"
            if let offset {
                path += "&offset=\(offset)"
            }
            return try await http.request(
                config: .route,
                method: .get,
                path: path,
                timeoutInterval: nil,
            )
        }
        
        func liquidationPrice(
            action: LiquidationPriceAction,
            amount: Decimal,
        ) async throws(BotAPIError) -> Decimal {
            struct Price: Decodable {
                
                enum CodingKeys: String, CodingKey {
                    case liquidationPrice = "liquidation_price"
                }
                
                let liquidationPrice: String
                
            }
            
            let formattedAmount = amount.formatted(MixinToken.transferCanonicalFormatStyle)
            var path = "/perps/markets/liquidation-price?amount=\(formattedAmount)"
            switch action {
            case let .open(marketID, side, leverage):
                path += "&action=open&market_id=\(marketID)&side=\(side.rawValue)&leverage=\(leverage)"
            case let .increasePosition(positionID):
                path += "&action=increase_position&position_id=\(positionID)"
            case let .increaseMargin(positionID):
                path += "&action=increase_margin&position_id=\(positionID)"
            case let .decreaseMargin(positionID):
                path += "&action=decrease_margin&position_id=\(positionID)"
            }
            let result: Price = try await http.request(
                config: .route,
                method: .get,
                path: path,
                timeoutInterval: nil,
            )
            if let liquidationPrice = Decimal(string: result.liquidationPrice, locale: .enUSPOSIX) {
                return liquidationPrice
            } else {
                logger.error(
                    category: BotServiceConfig.route.logCategory,
                    message: "GET \(path) failed: Invalid liquidation_price",
                )
                throw .decodingFailed("Invalid price")
            }
        }
        
    }
    
}
