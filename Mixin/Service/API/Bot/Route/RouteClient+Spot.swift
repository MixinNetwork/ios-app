import Foundation
import MixinClient

extension RouteClient {
    
    struct Spot: Sendable {
        
        private let http: BotHTTPClient
        private let logger: MixinLogger
        
        init(
            http: BotHTTPClient,
            logger: MixinLogger,
        ) {
            self.http = http
            self.logger = logger
        }
        
        func swappableTokens(
            source: RouteTokenSource,
        ) async throws(BotAPIError) -> [SwapToken.Codable] {
            let path = "/web3/tokens?version=\(Bundle.main.shortVersionString)&source=\(source.rawValue)"
            return try await http.request(
                config: .route,
                method: .get,
                path: path,
                timeoutInterval: nil,
            )
        }
        
        func stockTokens(
            source: RouteTokenSource,
        ) async throws(BotAPIError) -> [SwapToken.Codable] {
            let path = "/web3/tokens?version=\(Bundle.main.shortVersionString)&source=\(source.rawValue)&category=stock"
            return try await http.request(
                config: .route,
                method: .get,
                path: path,
                timeoutInterval: nil,
            )
        }
        
        func search(
            keyword: String,
            source: RouteTokenSource,
        ) async throws(BotAPIError) -> [SwapToken.Codable] {
            guard let encodedKeyword = keyword.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
                logger.error(
                    category: BotServiceConfig.route.logCategory,
                    message: "Token search failed: \(BotAPIError.invalidPath)",
                )
                throw .invalidPath
            }
            let path = "/web3/tokens/search/\(encodedKeyword)?source=\(source.rawValue)"
            do {
                return try await http.request(
                    config: .route,
                    method: .get,
                    path: path,
                    timeoutInterval: nil,
                )
            } catch .emptyResponse {
                return []
            } catch {
                throw error
            }
        }
        
        func quote(
            request: QuoteRequest,
        ) async throws(BotAPIError) -> QuoteResponse {
            try await http.request(
                config: .route,
                method: .get,
                path: "/web3/quote?" + request.asParameter(),
                timeoutInterval: nil,
            )
        }
        
        func swap(
            request: SwapRequest,
        ) async throws(BotAPIError) -> SwapResponse {
            try await http.request(
                config: .route,
                method: .post,
                path: "/web3/swap",
                body: request,
                timeoutInterval: nil,
            )
        }
        
        func tradeOrders(
            walletID: String?,
            limit: Int?,
            offset: String?,
            state: TradeOrder.State?,
        ) async throws(BotAPIError) -> [TradeOrder] {
            var queries: [String] = []
            if let walletID {
                queries.append("walletId=\(walletID)")
            }
            if let limit {
                queries.append("limit=\(limit)")
            }
            if let offset {
                queries.append("offset=\(offset)")
            }
            if let state {
                queries.append("state=\(state.rawValue)")
            }
            let path: String
            if queries.isEmpty {
                path = "/web3/swap/orders"
            } else {
                path = "/web3/swap/orders?" + queries.joined(separator: "&")
            }
            return try await http.request(
                config: .route,
                method: .get,
                path: path,
                timeoutInterval: nil,
            )
        }
        
        func tradeOrders(
            ids: [String],
        ) async throws(BotAPIError) -> [TradeOrder] {
            try await http.request(
                config: .route,
                method: .post,
                path: "/web3/swap/orders",
                body: ids,
                timeoutInterval: nil,
            )
        }
        
        func swapOrder(
            id: String,
        ) async throws(BotAPIError) -> TradeOrder {
            try await http.request(
                config: .route,
                method: .get,
                path: "/web3/swap/orders/\(id)",
                timeoutInterval: nil,
            )
        }
        
        func limitOrder(
            id: String,
        ) async throws(BotAPIError) -> TradeOrder {
            try await http.request(
                config: .route,
                method: .get,
                path: "/web3/limit_orders/\(id)",
                timeoutInterval: nil,
            )
        }
        
        func createLimitOrder(
            request: MixinLimitOrderRequest,
        ) async throws(BotAPIError) -> MixinLimitOrderResponse {
            try await http.request(
                config: .route,
                method: .post,
                path: "/web3/limit_orders",
                body: request,
                timeoutInterval: nil,
            )
        }
        
        func createLimitOrder(
            request: Web3LimitOrderRequest,
        ) async throws(BotAPIError) -> Web3LimitOrderResponse {
            try await http.request(
                config: .route,
                method: .post,
                path: "/web3/limit_orders",
                body: request,
                timeoutInterval: nil,
            )
        }
        
        func cancelLimitOrder(
            id: String,
        ) async throws(BotAPIError) -> TradeOrder {
            try await http.request(
                config: .route,
                method: .post,
                path: "/web3/limit_orders/\(id)/cancel",
                timeoutInterval: nil,
            )
        }
        
    }
    
}
