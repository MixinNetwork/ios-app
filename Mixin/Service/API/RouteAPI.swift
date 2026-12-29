import Foundation
import Alamofire
import CryptoKit
import MixinServices

final class RouteAPI {
    
    enum SigningError: Error {
        case missingPublicKey
        case missingPrivateKey
        case encodeMessage
        case emptyResponse
        case calculateAgreement
        case combineSealedBox
    }
    
    enum RPCError: Error {
        case invalidResponse
    }
    
}

// MARK: - Spot Trading
extension RouteAPI {
    
    static func swappableTokens(
        source: RouteTokenSource,
        completion: @escaping (MixinAPI.Result<[SwapToken.Codable]>) -> Void
    ) {
        let path = "/web3/tokens?version=\(Bundle.main.shortVersionString)&source=\(source.rawValue)"
        request(method: .get, path: path, completion: completion)
    }
    
    static func stockTokens(
        source: RouteTokenSource,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[SwapToken.Codable]>) -> Void
    ) {
        let path = "/web3/tokens?version=\(Bundle.main.shortVersionString)&source=\(source.rawValue)&category=stock"
        request(method: .get, path: path, queue: queue, completion: completion)
    }
    
    static func search(
        keyword: String,
        source: RouteTokenSource,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[SwapToken.Codable]>) -> Void
    ) -> Request? {
        guard let encodedKeyword = keyword.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            Logger.route.error(category: "RouteAPI", message: "Token search failed: \(MixinAPIError.invalidPath)")
            completion(.failure(.invalidPath))
            return nil
        }
        let path = "/web3/tokens/search/\(encodedKeyword)?source=\(source.rawValue)"
        return Self.request(method: .get, path: path, queue: queue, completion: completion)
    }
    
    static func quote(
        request: QuoteRequest,
        completion: @escaping (MixinAPI.Result<QuoteResponse>) -> Void
    ) -> Request {
        Self.request(method: .get, path: "/web3/quote?" + request.asParameter(), completion: completion)
    }
    
    static func swap(
        request: SwapRequest,
        completion: @escaping (MixinAPI.Result<SwapResponse>) -> Void
    ) {
        Self.request(method: .post, path: "/web3/swap", with: request, completion: completion)
    }
    
    static func tradeOrders(
        walletID: String,
        limit: Int?,
        offset: String?,
        state: TradeOrder.State? = nil,
    ) async throws -> [TradeOrder] {
        var path = "/web3/swap/orders?walletId=\(walletID)"
        if let limit {
            path.append("&limit=\(limit)")
        }
        if let offset {
            path.append("&offset=\(offset)")
        }
        if let state {
            path.append("&state=\(state.rawValue)")
        }
        return try await request(method: .get, path: path)
    }
    
    static func tradeOrders(
        limit: Int,
        offset: String?,
        walletID: String?,
        state: TradeOrder.State? = nil,
    ) -> MixinAPI.Result<[TradeOrder]> {
        var path = "/web3/swap/orders?limit=\(limit)"
        if let offset {
            path.append("&offset=\(offset)")
        }
        if let walletID {
            path.append("&walletId=\(walletID)")
        }
        if let state {
            path.append("&state=\(state.rawValue)")
        }
        return request(method: .get, path: path)
    }
    
    static func tradeOrders(
        ids: [String],
    ) async throws -> [TradeOrder] {
        try await request(method: .post, path: "/web3/swap/orders", with: ids)
    }
    
    static func swapOrder(
        id: String,
    ) async throws -> TradeOrder {
        try await request(method: .get, path: "/web3/swap/orders/\(id)")
    }
    
    static func limitOrder(
        id: String,
    ) async throws -> TradeOrder {
        try await request(method: .get, path: "/web3/limit_orders/\(id)")
    }
    
    static func createLimitOrder(
        request: MixinLimitOrderRequest,
        completion: @escaping (MixinAPI.Result<MixinLimitOrderResponse>) -> Void
    ) {
        Self.request(method: .post, path: "/web3/limit_orders", with: request, completion: completion)
    }
    
    static func createLimitOrder(
        request: Web3LimitOrderRequest,
        completion: @escaping (MixinAPI.Result<Web3LimitOrderResponse>) -> Void
    ) {
        Self.request(method: .post, path: "/web3/limit_orders", with: request, completion: completion)
    }
    
    static func cancelLimitOrder(
        id: String,
        completion: @escaping (MixinAPI.Result<TradeOrder>) -> Void
    ) {
        request(method: .post, path: "/web3/limit_orders/\(id)/cancel", completion: completion)
    }
    
}

// MARK: - Perpetual Futures
extension RouteAPI {
    
    enum AutoClosingPrice {
        
        case delete
        case value(String)
        
        func asParameter() -> String {
            switch self {
            case .delete:
                ""
            case .value(let value):
                value
            }
        }
        
    }
    
    enum LiquidationPriceAction {
        case open(marketID: String, side: PerpetualOrderSide, leverage: Int)
        case increasePosition(positionID: String)
        case increaseMargin(positionID: String)
        case decreaseMargin(positionID: String)
    }
    
    static func perpsMarkets(
        category: PerpetualMarket.RequestCategory,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[PerpetualMarket]>) -> Void
    ) {
        request(
            method: .get,
            path: "/perps/markets?category=\(category.rawValue)",
            queue: queue,
            completion: completion
        )
    }
    
    static func perpsMarket(
        marketID: String,
        queue: DispatchQueue = .main,
        completion: @escaping (MixinAPI.Result<PerpetualMarket>) -> Void
    ) {
        request(
            method: .get,
            path: "/perps/markets/" + marketID,
            queue: queue,
            completion: completion
        )
    }
    
    static func favoritePerpsMarket(
        marketID: String,
        completion: @escaping (MixinAPI.Result<Empty>) -> Void
    ) {
        request(
            method: .post,
            path: "/perps/markets/\(marketID)/favorite",
            completion: completion
        )
    }
    
    static func favoritePerpsMarkets(
        marketIDs: [String],
        completion: @escaping (MixinAPI.Result<Empty>) -> Void
    ) {
        request(
            method: .post,
            path: "/perps/markets/favorites",
            with: marketIDs,
            completion: completion
        )
    }
    
    static func unfavoritePerpsMarket(
        marketID: String,
        completion: @escaping (MixinAPI.Result<Empty>) -> Void
    ) {
        request(
            method: .post,
            path: "/perps/markets/\(marketID)/unfavorite",
            completion: completion
        )
    }
    
    static func perpsMarketCandles(
        marketID: String,
        timeFrame: PerpetualTimeFrame,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<PerpetualMarketCandle>) -> Void
    ) {
        request(
            method: .get,
            path: "/perps/markets/candles?market_id=\(marketID)&time_frame=\(timeFrame.rawValue)",
            queue: queue,
            completion: completion
        )
    }
    
    static func acceptedPerpsOrderAssets(
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[String]>) -> Void
    ) {
        request(
            method: .get,
            path: "/perps/orders/accepted-assets",
            queue: queue,
            completion: completion,
        )
    }
    
    static func acceptedPerpsOrderAssets() async throws -> [String] {
        try await request(
            method: .get,
            path: "/perps/orders/accepted-assets",
        )
    }
    
    static func openPerpsOrder(
        orderRequest: OpenPerpetualOrderRequest,
        completion: @escaping (MixinAPI.Result<OpenPerpetualOrderResponse>) -> Void
    ) {
        request(
            method: .post,
            path: "/perps/orders/open",
            with: orderRequest,
            completion: completion,
        )
    }
    
    static func updatePerpsTPSL(
        positionID: String,
        takeProfitPrice: AutoClosingPrice?,
        stopLossPrice: AutoClosingPrice?,
        completion: @escaping (MixinAPI.Result<PerpetualPosition>) -> Void
    ) {
        var params = ["position_id": positionID]
        params["take_profit_price"] = takeProfitPrice?.asParameter()
        params["stop_loss_price"] = stopLossPrice?.asParameter()
        request(
            method: .post,
            path: "/perps/positions/tpsl",
            with: params,
            completion: completion,
        )
    }
    
    static func increasePerpsMargin(
        positionID: String,
        assetID: String,
        amount: String,
        destination: String?,
        completion: @escaping (MixinAPI.Result<OpenPerpetualOrderResponse>) -> Void
    ) {
        var params = [
            "type": "increase",
            "asset_id": assetID,
            "amount": amount,
        ]
        if let destination {
            params["destination"] = destination
        }
        request(
            method: .post,
            path: "/perps/positions/\(positionID)/margin",
            with: params,
            completion: completion,
        )
    }
    
    @discardableResult
    static func decreasePerpsMargin(
        positionID: String,
        amount: String,
    ) async throws -> Empty {
        try await request(
            method: .post,
            path: "/perps/positions/\(positionID)/margin",
            with: [
                "type": "decrease",
                "amount": amount,
            ],
        )
    }
    
    static func increasePerpsPosition(
        positionID: String,
        assetID: String,
        amount: String,
        destination: String?,
        leaderPositionID: String?,
        completion: @escaping (MixinAPI.Result<OpenPerpetualOrderResponse>) -> Void
    ) {
        var params = [
            "asset_id": assetID,
            "amount": amount,
        ]
        if let destination {
            params["destination"] = destination
        }
        if let leaderPositionID {
            params["leader_position_id"] = leaderPositionID
        }
        request(
            method: .post,
            path: "/perps/positions/\(positionID)/increase",
            with: params,
            completion: completion,
        )
    }
    
    static func closePerpsOrder(
        positionID: String,
        quantity: String,
    ) async throws -> ClosePerpetualOrderResponse {
        try await request(
            method: .post,
            path: "/perps/orders/close",
            with: [
                "position_id": positionID,
                "quantity": quantity,
            ],
        )
    }
    
    static func positions(
        walletID: String,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[PerpetualPosition]>) -> Void
    ) {
        request(
            method: .get,
            path: "/perps/positions?wallet_id=\(walletID)",
            queue: queue,
            completion: completion,
        )
    }
    
    static func perpsOrders(
        walletID: String,
        offset: String?,
        limit: Int = 100,
    ) async throws -> [PerpetualOrder] {
        var path = "/perps/orders?wallet_id=\(walletID)&limit=\(limit)"
        if let offset {
            path += "&offset=\(offset)"
        }
        return try await request(method: .get, path: path)
    }
    
    static func perpsLiquidationPrice(
        action: LiquidationPriceAction,
        amount: Decimal,
    ) async throws -> Decimal {
        struct Price: Decodable {
            
            enum CodingKeys: String, CodingKey {
                case liquidationPrice = "liquidation_price"
            }
            
            let liquidationPrice: String
            
        }
        
        let amount = amount.formatted(MixinToken.transferCanonicalFormatStyle)
        var path = "/perps/markets/liquidation-price?amount=\(amount)"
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
        let result: Price = try await Self.request(method: .get, path: path)
        if let liquidationPrice = Decimal(string: result.liquidationPrice, locale: .enUSPOSIX) {
            return liquidationPrice
        } else {
            let error = DecodingError.dataCorrupted(
                .init(
                    codingPath: [Price.CodingKeys.liquidationPrice],
                    debugDescription: "Invalid price"
                )
            )
            Logger.route.error(category: "RouteAPI", message: "GET \(path) failed: \(error)")
            throw MixinAPIError.invalidJSON(error)
        }
    }
    
}

// MARK: - Markets
extension RouteAPI {
    
    static func globalMarket(
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<GlobalMarket>) -> Void
    ) {
        request(method: .get, path: "/markets/globals", queue: queue, completion: completion)
    }
    
    @discardableResult
    static func markets(
        category: Market.RequestCategory,
        topMoversDuration: MarketChangePeriod? = nil,
        limit: Int?,
        queue: DispatchQueue = .main,
        completion: @escaping (MixinAPI.Result<[Market]>) -> Void
    ) -> Request {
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
        return request(method: .get, path: path, queue: queue, completion: completion)
    }
    
    static func markets(
        id: String,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<Market>) -> Void
    ) {
        request(method: .get, path: "/markets/" + id, queue: queue, completion: completion)
    }
    
    static func markets(
        ids: [String],
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[Market]>) -> Void
    ) {
        request(method: .post, path: "/markets/fetch", with: ids, queue: queue, completion: completion)
    }
    
    static func markets(
        keyword: String,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[Market]>) -> Void
    ) {
        request(method: .get, path: "/markets/search/" + keyword, queue: queue, completion: completion)
    }
    
    static func favoriteMarket(
        coinID: String,
        completion: @escaping (MixinAPI.Result<Empty>) -> Void
    ) {
        request(method: .post, path: "/markets/\(coinID)/favorite", completion: completion)
    }
    
    static func favoriteMarkets(
        coinIDs: [String],
        completion: @escaping (MixinAPI.Result<Empty>) -> Void
    ) {
        request(method: .post, path: "/markets/favorites", with: coinIDs, completion: completion)
    }
    
    static func unfavoriteMarket(
        coinID: String,
        completion: @escaping (MixinAPI.Result<Empty>) -> Void
    ) {
        request(method: .post, path: "/markets/\(coinID)/unfavorite", completion: completion)
    }
    
    static func priceHistory(
        id: String,
        period: PriceHistoryPeriod,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<PriceHistory>) -> Void
    ) {
        request(
            method: .get,
            path: "/markets/\(id)/price-history?type=\(period.rawValue)",
            queue: queue,
            completion: completion
        )
    }
    
    static func addMarketAlert(
        coinID: String,
        type: MarketAlert.AlertType,
        frequency: MarketAlert.AlertFrequency,
        value: String,
        completion: @escaping (MixinAPI.Result<MarketAlert>) -> Void
    ) {
        let parameters = [
            "coin_id": coinID,
            "type": type.rawValue,
            "frequency": frequency.rawValue,
            "value": value
        ]
        request(
            method: .post,
            path: "/prices/alerts",
            with: parameters,
            completion: completion
        )
    }
    
    static func postAction(
        alertID: String,
        action: MarketAlert.Action,
        completion: @escaping (MixinAPI.Result<Empty>) -> Void
    ) {
        request(
            method: .post,
            path: "/prices/alerts/\(alertID)",
            with: ["action": action.rawValue],
            completion: completion
        )
    }
    
    static func updateMarketAlert(
        alert: MarketAlert,
        completion: @escaping (MixinAPI.Result<MarketAlert>) -> Void
    ) {
        let parameters = [
            "action": "update",
            "type": alert.type.rawValue,
            "frequency": alert.frequency.rawValue,
            "value": alert.value
        ]
        request(
            method: .post,
            path: "/prices/alerts/\(alert.alertID)",
            with: parameters,
            completion: completion
        )
    }
    
    static func marketAlerts(
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[MarketAlert]>) -> Void
    ) {
        request(
            method: .get,
            path: "/prices/alerts",
            queue: queue,
            completion: completion
        )
    }
    
}

// MARK: - Web3 Wallets
extension RouteAPI {
    
    static func dapps(
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[Web3ChainUpdate]>) -> Void
    ) {
        request(method: .get, path: "/web3/dapps", queue: queue, completion: completion)
    }
    
    static func wallets() async throws -> [CreateWalletResponse] {
        try await request(method: .get, path: "/wallets")
    }
    
    static func createWallet<Request: CreateWalletRequest>(
        _ wallet: Request,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<CreateWalletResponse>) -> Void
    ) {
        request(
            method: .post,
            path: "/wallets",
            with: wallet,
            queue: queue,
            completion: completion
        )
    }
    
    static func createWallet<Request: CreateWalletRequest>(
        _ wallet: Request
    ) async throws -> CreateWalletResponse {
        try await request(method: .post, path: "/wallets", with: wallet)
    }
    
    static func renameWallet(
        id: String,
        name: String,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<Web3Wallet>) -> Void
    ) {
        request(
            method: .post,
            path: "/wallets/\(id)",
            with: ["name": name],
            queue: queue,
            completion: completion
        )
    }
    
    static func renameWallet(id: String, name: String) async throws -> Web3Wallet {
        try await request(
            method: .post,
            path: "/wallets/\(id)",
            with: ["name": name],
        )
    }
    
    static func updateWallet(
        id: String,
        appendingAddresses addresses: [CreateSigningWalletRequest.SignedAddress]
    ) async throws -> [Web3Address] {
        struct Response: Decodable {
            let addresses: [Web3Address]
        }
        let response: Response = try await request(
            method: .post,
            path: "/wallets/\(id)",
            with: ["addresses": addresses],
        )
        return response.addresses
    }
    
    static func deleteWallet(
        id: String,
        completion: @escaping (MixinAPI.Result<Empty>) -> Void
    ) {
        request(
            method: .post,
            path: "/wallets/\(id)/delete",
            completion: completion
        )
    }
    
    static func assets(
        walletID: String,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[Web3Token]>) -> Void
    ) {
        request(
            method: .get,
            path: "/wallets/\(walletID)/assets",
            queue: queue,
            completion: completion
        )
    }
    
    static func assets(
        searchAddresses addresses: [String],
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[AddressAssets]>) -> Void
    ) {
        request(
            method: .post,
            path: "/assets/search/address",
            with: ["addresses": addresses],
            queue: queue,
            completion: completion
        )
    }
    
    static func asset(assetID: String, address: String) async throws -> Web3Token {
        try await request(method: .get, path: "/assets/\(assetID)?address=\(address)")
    }
    
    static func asset(
        assetID: String,
        address: String,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<Web3Token>) -> Void
    ) {
        request(
            method: .get,
            path: "/assets/\(assetID)?address=\(address)",
            queue: queue,
            completion: completion
        )
    }
    
    static func addresses(walletID: String) -> MixinAPI.Result<[Web3Address]> {
        let semaphore = DispatchSemaphore(value: 0)
        var result: MixinAPI.Result<[Web3Address]> = .failure(.foundNilResult)
        request(method: .get, path: "/wallets/\(walletID)/addresses") { theResult in
            result = theResult
            semaphore.signal()
        }
        semaphore.wait()
        return result
    }
    
    static func addresses(walletID: String) async throws -> [Web3Address] {
        try await request(method: .get, path: "/wallets/\(walletID)/addresses")
    }
    
    static func transactions(address: String, offset: String?, limit: Int) -> MixinAPI.Result<[Web3Transaction]> {
        let semaphore = DispatchSemaphore(value: 0)
        var result: MixinAPI.Result<[Web3Transaction]> = .failure(.foundNilResult)
        var path = "/transactions?address=\(address)&limit=\(limit)"
        if let offset {
            path.append("&offset=\(offset)")
        }
        request(method: .get, path: path) { theResult in
            result = theResult
            semaphore.signal()
        }
        semaphore.wait()
        return result
    }
    
    static func transaction(chainID: String, hash: String) -> MixinAPI.Result<Web3RawTransaction> {
        request(
            method: .get,
            path: "/web3/transactions/\(hash)?chain_id=\(chainID)"
        )
    }
    
    static func transaction(chainID: String, hash: String) async throws -> Web3RawTransaction {
        try await request(
            method: .get,
            path: "/web3/transactions/\(hash)?chain_id=\(chainID)"
        )
    }
    
    static func simulateEthereumTransaction(
        chainID: String,
        from: String,
        rawTransaction: String
    ) async throws -> TransactionSimulation {
        try await request(
            method: .post,
            path: "/web3/transactions/simulate",
            with: [
                "chain_id": chainID,
                "from": from,
                "raw_transaction": rawTransaction,
            ]
        )
    }
    
    static func simulateSolanaTransaction(
        from: String,
        rawTransaction: String
    ) async throws -> TransactionSimulation {
        try await request(
            method: .post,
            path: "/web3/transactions/simulate",
            with: [
                "chain_id": ChainID.solana,
                "from": from,
                "raw_transaction": rawTransaction,
            ]
        )
    }
    
    static func simulateTronTransaction(
        from: String,
        to: String?,
        rawTransaction: String,
    ) async throws -> TransactionSimulation {
        var parameters: [String: Any] = [
            "chain_id": ChainID.tron,
            "from": from,
            "raw_transaction": rawTransaction,
        ]
        if let to {
            parameters["to"] = to
        }
        return try await request(
            method: .post,
            path: "/web3/transactions/simulate",
            with: parameters
        )
    }
    
    static func postTronTransaction(
        from: String,
        to: String?,
        rawTransaction: String,
        feeType: FeeType?,
    ) async throws -> RichWeb3RawTransaction {
        var parameters: [String: Any] = [
            "chain_id": ChainID.tron,
            "from": from,
            "raw_transaction": rawTransaction,
        ]
        if let to {
            parameters["to"] = to
        }
        if let feeType {
            parameters["fee_type"] = feeType.rawValue
        }
        return try await request(
            method: .post,
            path: "/web3/transactions",
            with: parameters
        )
    }
    
    static func postTransaction(
        chainID: String,
        from: String,
        rawTransaction: String,
        feeType: FeeType?,
    ) async throws -> RichWeb3RawTransaction {
        var parameters = [
            "chain_id": chainID,
            "from": from,
            "raw_transaction": rawTransaction,
        ]
        if let feeType {
            parameters["fee_type"] = feeType.rawValue
        }
        return try await request(
            method: .post,
            path: "/web3/transactions",
            with: parameters
        )
    }
    
    static func userAddressDestination(
        userID: String,
        chainID: String,
        completion: @escaping (MixinAPI.Result<String>) -> Void
    ) {
        struct UserAddressView: Decodable {
            let destination: String
        }
        request(
            method: .get,
            path: "/users/\(userID)/address?chain_id=\(chainID)"
        ) { (result: MixinAPI.Result<UserAddressView>) in
            completion(result.map(\.destination))
        }
    }
    
    static func walletOutputs(
        assetID: String,
        address: String,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<[Web3Output]>) -> Void
    ) {
        request(
            method: .get,
            path: "/wallets/outputs?asset_id=\(assetID)&address=\(address)",
            queue: queue,
            completion: completion
        )
    }
    
    static func gaslessFees(
        from: String,
        to: String,
        assetID: String,
        chainID: String,
    ) async throws -> [GaslessFee] {
#if DEBUG
        if await Web3Diagnostic.disableGasless {
            throw Web3Diagnostic.DiagnosticError.gaslessDisabled
        }
#endif
        struct Response: Decodable {
            let fees: [GaslessFee]
        }
        let response: Response = try await request(
            method: .post,
            path: "/web3/gasless/fees",
            with: [
                "from": from,
                "to": to,
                "asset_id": assetID,
                "chain_id": chainID,
            ],
        )
        return response.fees
    }
    
    static func gaslessPrepare(
        from: String,
        to: String,
        assetID: String,
        amount: String,
        feeAssetID: String,
        feeAmount: String?,
        chainID: String,
    ) async throws -> GaslessTransactionProposal {
#if DEBUG
        if await Web3Diagnostic.disableGasless {
            throw Web3Diagnostic.DiagnosticError.gaslessDisabled
        }
#endif
        var parameters = [
            "from": from,
            "to": to,
            "asset_id": assetID,
            "amount": amount,
            "fee_asset_id": feeAssetID,
            "chain_id": chainID,
        ]
        if let feeAmount {
            parameters["fee_amount"] = feeAmount
        }
        return try await request(
            method: .post,
            path: "/web3/gasless/prepare",
            with: parameters,
        )
    }
    
    static func gaslessSubmit(
        transaction: SignedEVMGaslessTransactionProposal
    ) async throws -> String {
        struct Response: Decodable {
            let sponsor_tx_id: String
        }
        
        let response: Response = try await request(
            method: .post,
            path: "/web3/gasless/submit",
            with: transaction,
        )
        return response.sponsor_tx_id
    }
    
    static func gaslessTransaction(
        id: String
    ) -> MixinAPI.Result<GaslessTransaction> {
        request(
            method: .get,
            path: "/web3/gasless/transactions/" + id,
        )
    }
    
}

// MARK: - RPC
extension RouteAPI {
    
    struct EthereumFee: Decodable {
        
        enum CodingKeys: String, CodingKey {
            case gasLimit = "gas_limit"
            case maxFeePerGas = "max_fee_per_gas"
            case maxPriorityFeePerGas = "max_priority_fee_per_gas"
        }
        
        let gasLimit: String
        let maxFeePerGas: String
        let maxPriorityFeePerGas: String
        
    }
    
    struct BitcoinNetworkInfo: Decodable {
        
        enum CodingKeys: String, CodingKey {
            case feeRate = "fee_rate"
            case minFee = "min_fee"
        }
        
        let feeRate: String
        let decimalFeeRate: Decimal
        let minimalFee: Decimal
        let incrementalFee: Decimal = 1
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let feeRate = try container.decode(String.self, forKey: .feeRate)
            let minFee = try container.decode(String.self, forKey: .minFee)
            guard let decimalFeeRate = Decimal(string: feeRate, locale: .enUSPOSIX) else {
                throw DecodingError.dataCorruptedError(
                    forKey: CodingKeys.feeRate,
                    in: container,
                    debugDescription: "Invalid number"
                )
            }
            guard let decimalMinimum = Decimal(string: minFee, locale: .enUSPOSIX) else {
                throw DecodingError.dataCorruptedError(
                    forKey: CodingKeys.minFee,
                    in: container,
                    debugDescription: "Invalid number"
                )
            }
            self.feeRate = feeRate
            self.decimalFeeRate = decimalFeeRate
            self.minimalFee = decimalMinimum
        }
        
    }
    
    struct SolanaAccountInfo: Decodable {
        let owner: String
    }
    
    struct TronFee: Decodable {
        
        enum CodingKeys: String, CodingKey {
            case estimatedFee = "estimated_fee"
            case feeLimit = "fee_limit"
        }
        
        let estimatedFeeSun: Int64
        let feeLimitSun: Int64?
        
        var estimatedFeeTRX: Decimal {
            Decimal(estimatedFeeSun) * .sun
        }
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let estimatedFeeString = try container.decode(String.self, forKey: .estimatedFee)
            guard let estimatedFeeSun = Int64(estimatedFeeString), estimatedFeeSun >= 0 else {
                throw DecodingError.dataCorruptedError(
                    forKey: CodingKeys.estimatedFee,
                    in: container,
                    debugDescription: "Invalid TRON estimated_fee"
                )
            }
            let feeLimitSun: Int64?
            if let feeLimitString = try container.decodeIfPresent(String.self, forKey: .feeLimit),
               let parsed = Int64(feeLimitString),
               parsed > 0
            {
                feeLimitSun = parsed
            } else {
                feeLimitSun = nil
            }
            self.estimatedFeeSun = estimatedFeeSun
            self.feeLimitSun = feeLimitSun
        }
        
    }
    
    struct TronBlockReferenceResponse: Decodable {
        
        private struct BlockHeader: Decodable {
            struct RawData: Decodable {
                enum CodingKeys: String, CodingKey {
                    case number
                    case timestamp
                }
                
                let number: Int64
                let timestamp: Int64
                
                init(from decoder: any Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    self.number = try Self.decodeInt64(from: container, forKey: .number)
                    self.timestamp = try Self.decodeInt64(from: container, forKey: .timestamp)
                }
                
                private static func decodeInt64(
                    from container: KeyedDecodingContainer<CodingKeys>,
                    forKey key: CodingKeys,
                ) throws -> Int64 {
                    if let value = try? container.decode(Int64.self, forKey: key) {
                        return value
                    }
                    if let string = try? container.decode(String.self, forKey: key),
                       let value = Int64(string)
                    {
                        return value
                    }
                    throw DecodingError.dataCorruptedError(
                        forKey: key,
                        in: container,
                        debugDescription: "Invalid TRON block integer"
                    )
                }
            }
            let rawData: RawData
            
            enum CodingKeys: String, CodingKey {
                case rawData = "raw_data"
            }
        }
        
        private enum CodingKeys: String, CodingKey {
            case blockID
            case blockHeader = "block_header"
        }
        
        let reference: Tron.BlockReference
        
        init(from decoder: any Decoder) throws {
            if let singleValue = try? decoder.singleValueContainer(),
               let rawJSON = try? singleValue.decode(String.self)
            {
                do {
                    self.reference = try Tron.BlockReference.parse(jsonString: rawJSON)
                    return
                } catch {
                    throw DecodingError.dataCorruptedError(
                        in: singleValue,
                        debugDescription: "Invalid TRON block JSON string"
                    )
                }
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let blockIDRaw = try container.decode(String.self, forKey: .blockID)
            let blockHeader = try container.decode(BlockHeader.self, forKey: .blockHeader)
            let object: [String: Any] = [
                "blockID": blockIDRaw,
                "block_header": [
                    "raw_data": [
                        "number": blockHeader.rawData.number,
                        "timestamp": blockHeader.rawData.timestamp,
                    ],
                ],
            ]
            do {
                self.reference = try Tron.BlockReference.parse(jsonObject: object)
            } catch {
                throw DecodingError.dataCorruptedError(
                    forKey: CodingKeys.blockID,
                    in: container,
                    debugDescription: "Invalid TRON block reference"
                )
            }
        }
        
    }
    
    static func bitcoinNetworkInfo(feeRate: String?) async throws -> BitcoinNetworkInfo {
        var parameters = [
            "chain_id": ChainID.bitcoin,
        ]
        if let feeRate {
            // Used in RBF transactions
            parameters["fee_rate"] = feeRate
        }
        return try await request(
            method: .post,
            path: "/web3/estimate-fee",
            with: parameters
        )
    }
    
    static func pearlNetworkInfo(feeRate: String?) async throws -> BitcoinNetworkInfo {
        var parameters = [
            "chain_id": ChainID.pearl,
        ]
        if let feeRate {
            // Used in RBF transactions
            parameters["fee_rate"] = feeRate
        }
        return try await request(
            method: .post,
            path: "/web3/estimate-fee",
            with: parameters
        )
    }
    
    static func estimatedEthereumFee(
        mixinChainID: String,
        from: String,
        to: String,
        value: String,
        data: String,
    ) async throws -> EthereumFee {
        try await request(
            method: .post,
            path: "/web3/estimate-fee",
            with: [
                "chain_id": mixinChainID,
                "from": from,
                "to": to,
                "value": value,
                "data": data,
            ]
        )
    }
    
    static func ethereumLatestTransactionCount(
        chainID: String,
        address: String
    ) async throws -> String {
        var hexCount: String = try await request(
            method: .post,
            path: "/web3/rpc?chain_id=\(chainID)",
            with: [
                "method": "eth_getTransactionCount",
                "params": [address, "latest"]
            ]
        )
        if hexCount.hasPrefix("0x") {
            hexCount.removeFirst(2)
        }
        return hexCount
    }
    
    static func solanaPriorityFee(base64Transaction: String) async throws -> PriorityFee {
        try await request(
            method: .post,
            path: "/web3/estimate-fee",
            with: [
                "chain_id": ChainID.solana,
                "raw_transaction": base64Transaction,
            ]
        )
    }
    
    static func estimatedTronFee(
        from: String,
        to: String,
        data: String?,
    ) async throws -> TronFee {
        var parameters: [String: Any] = [
            "chain_id": ChainID.tron,
            "from": from,
            "to": to,
        ]
        if let data {
            parameters["data"] = data
        }
        return try await request(
            method: .post,
            path: "/web3/estimate-fee",
            with: parameters
        )
    }
    
    static func tronLatestBlockReference() async throws -> Tron.BlockReference {
        let response: TronBlockReferenceResponse = try await request(
            method: .post,
            path: "/web3/rpc?chain_id=\(ChainID.tron)",
            with: [
                "method": "wallet/getblock",
                "params": [["detail": false]],
            ]
        )
        return response.reference
    }
    
    static func solanaLatestBlockhash() async throws -> String {
        
        struct Response: Decodable {
            let blockhash: String
        }
        
        let result: String = try await request(
            method: .post,
            path: "/web3/rpc?chain_id=\(ChainID.solana)",
            with: ["method": "getLatestBlockhash"]
        )
        do {
            guard let data = result.data(using: .utf8) else {
                throw RPCError.invalidResponse
            }
            let response = try JSONDecoder.default.decode(Response.self, from: data)
            return response.blockhash
        } catch {
            Logger.route.error(category: "RouteAPI", message: "Decode getLatestBlockhash failed: \(error)")
            throw error
        }
    }
    
    static func solanaAccountExists(pubkey: String) async throws -> Bool {
        let result: String = try await request(
            method: .post,
            path: "/web3/rpc?chain_id=\(ChainID.solana)",
            with: [
                "method": "getAccountInfo",
                "params": [
                    pubkey,
                    ["encoding": "jsonParsed"],
                ],
            ]
        )
        return result != "null"
    }
    
    static func solanaGetAccountInfo(pubkey: String) async throws -> SolanaAccountInfo {
        let result: String = try await request(
            method: .post,
            path: "/web3/rpc?chain_id=\(ChainID.solana)",
            with: [
                "method": "getAccountInfo",
                "params": [
                    pubkey,
                    [
                        "commitment": "finalized",
                        "encoding": "jsonParsed",
                    ],
                ],
            ]
        )
        do {
            guard let data = result.data(using: .utf8) else {
                throw RPCError.invalidResponse
            }
            return try JSONDecoder.default.decode(SolanaAccountInfo.self, from: data)
        } catch {
            Logger.route.error(category: "RouteAPI", message: "Decode getAccountInfo failed: \(error)")
            throw error
        }
    }
    
}

// MARK: - Buy
extension RouteAPI {
    
    static func profile() async throws -> RouteProfile {
        try await withCheckedThrowingContinuation { continuation in
            Self.request(method: .get, path: "/profile") { result in
                continuation.resume(with: result)
            }
        }
    }
    
    static func quote(
        currency: String,
        assetID: String,
        completion: @escaping (MixinAPI.Result<RouteQuote>) -> Void
    ) {
        request(
            method: .post,
            path: "/quote",
            with: [
                "currency": currency,
                "asset_id": assetID,
            ],
            completion: completion
        )
    }
    
    static func rampURL(
        amount: String,
        assetID: String,
        currency: String,
        destination: String,
        phoneVerifiedAt: String?,
        phone: String?,
    ) async throws -> URL {
        struct Response: Decodable {
            let url: URL
        }
        var parameters = [
            "amount": amount,
            "asset_id": assetID,
            "currency": currency,
            "destination": destination,
        ]
        if let phoneVerifiedAt {
            parameters["phone_verified_at"] = phoneVerifiedAt
        }
        if let phone {
            parameters["phone"] = phone
        }
        let response: Response = try await request(
            method: .post,
            path: "/ramp/weburl",
            with: parameters
        )
        return response.url
    }
    
}

// MARK: - Signing
extension RouteAPI {
    
    public struct Signature {
        let timestamp: String
        let signature: String
    }
    
    public static func sign(
        appID: String,
        reloadPublicKey: Bool,
        method: String,
        path: String,
        body: Data?
    ) throws -> Signature {
        let appPublicKey: Data
        if !reloadPublicKey, let bpk = AppGroupUserDefaults.appPublicKey[appID] {
            appPublicKey = bpk
        } else {
            switch UserAPI.fetchSessions(userIds: [appID]) {
            case let .failure(error):
                throw error
            case let .success(sessions):
                guard
                    let publicKey = sessions.first?.publicKey,
                    let bpk = Data(base64URLEncoded: publicKey)
                else {
                    throw SigningError.missingPublicKey
                }
                AppGroupUserDefaults.appPublicKey[appID] = bpk
                appPublicKey = bpk
            }
        }
        
        guard let secret = AppGroupKeychain.sessionSecret else {
            throw SigningError.missingPrivateKey
        }
        let privateKey = try Ed25519PrivateKey(rawRepresentation: secret)
        let usk = privateKey.x25519Representation
        guard let keyData = AgreementCalculator.agreement(publicKey: appPublicKey, privateKey: usk) else {
            throw SigningError.calculateAgreement
        }
        
        let timestamp = "\(Int64(Date().timeIntervalSince1970))"
        guard var message = (timestamp + method + path).data(using: .utf8) else {
            throw SigningError.encodeMessage
        }
        if let body {
            message.append(body)
        }
        
        let hash = HMACSHA256.mac(for: message, using: keyData)
        let signature = (myUserId.data(using: .utf8)! + hash).base64RawURLEncodedString()
        
        return Signature(timestamp: timestamp, signature: signature)
    }
    
    public struct Config {
        
        static let route = Config(
            botUserID: BotUserID.mixinRoute,
            host: "https://api.route.mixin.one"
        )
        
        static let rewards = Config(
            botUserID: BotUserID.rewards,
            host: "https://api.reward.mixin.one"
        )
        
        static let cash = Config(
            botUserID: BotUserID.mixinCash,
            host: "https://api.cash.mixin.one"
        )
        
        static let earn = Config(
            botUserID: BotUserID.mixinEarn,
            host: "https://api.earn.mixin.one"
        )
        
        let botUserID: String
        let host: String
        
    }
    
    private final class RouteSigningInterceptor: RequestInterceptor {
        
        private let method: HTTPMethod
        private let path: String
        private let config: Config
        private let timeoutInterval: TimeInterval?
        
        init(
            method: HTTPMethod,
            path: String,
            config: Config,
            timeoutInterval: TimeInterval? = nil
        ) {
            self.method = method
            self.path = path
            self.config = config
            self.timeoutInterval = timeoutInterval
        }
        
        func adapt(
            _ urlRequest: URLRequest,
            for session: Alamofire.Session,
            completion: @escaping (Result<URLRequest, Swift.Error>) -> Void
        ) {
            do {
                let signature = try RouteAPI.sign(
                    appID: config.botUserID,
                    reloadPublicKey: false, // The bot guarantees for not changing the public key
                    method: method.rawValue,
                    path: path,
                    body: urlRequest.httpBody
                )
                var request = urlRequest
                request.setValue(signature.signature, forHTTPHeaderField: "MR-ACCESS-SIGN")
                request.setValue(signature.timestamp, forHTTPHeaderField: "MR-ACCESS-TIMESTAMP")
                request.setValue(MixinAPI.userAgent, forHTTPHeaderField: "User-Agent")
                if let timeoutInterval {
                    request.timeoutInterval = timeoutInterval
                }
                
                completion(.success(request))
            } catch {
                completion(.failure(error))
            }
        }
        
    }
    
}

// MARK: - Implementation
extension RouteAPI {
    
    private struct ResponseObject<Response: Decodable>: Decodable {
        let data: Response?
        let error: MixinAPIResponseError?
    }
    
    @discardableResult
    private static func request<Parameters: Encodable, Response>(
        method: HTTPMethod,
        path: String,
        with parameters: Parameters? = nil,
        config: Config = .route,
        queue: DispatchQueue = .main,
        completion: @escaping (MixinAPI.Result<Response>) -> Void
    ) -> Request {
        let url = config.host + path
        let interceptor = RouteSigningInterceptor(
            method: method,
            path: path,
            config: config
        )
        let dataRequest = AF.request(
            url,
            method: method,
            parameters: parameters,
            encoder: .json,
            interceptor: interceptor
        )
        return request(
            dataRequest,
            method: method,
            url: url,
            queue: queue,
            completion: completion,
        )
    }
    
    @discardableResult
    static func request<Response>(
        method: HTTPMethod,
        path: String,
        with parameters: [String: Any]? = nil,
        config: Config = .route,
        queue: DispatchQueue = .main,
        completion: @escaping (MixinAPI.Result<Response>) -> Void
    ) -> Request {
        let url = config.host + path
        let interceptor = RouteSigningInterceptor(
            method: method,
            path: path,
            config: config
        )
        let dataRequest = AF.request(
            url,
            method: method,
            parameters: parameters,
            encoding: JSONEncoding.default,
            interceptor: interceptor
        )
        return request(
            dataRequest,
            method: method,
            url: url,
            queue: queue,
            completion: completion,
        )
    }
    
    static func request<Response>(
        method: HTTPMethod,
        path: String,
        parameters: [String: Any]? = nil,
        config: Config = .route,
    ) -> MixinAPI.Result<Response> {
        var result: MixinAPI.Result<Response> = .failure(.foundNilResult)
        
        let semaphore = DispatchSemaphore(value: 0)
        let url = config.host + path
        let interceptor = RouteSigningInterceptor(
            method: method,
            path: path,
            config: config,
            timeoutInterval: 5
        )
        let dataRequest = AF.request(
            url,
            method: method,
            parameters: parameters,
            encoding: JSONEncoding.default,
            interceptor: interceptor
        )
        
        request(dataRequest, method: method, url: url, queue: .global()) { theResult in
            result = theResult
            semaphore.signal()
        }
        semaphore.wait()
        
        return result
    }
    
    @discardableResult
    private static func request<Parameters: Encodable, Response: Decodable>(
        method: HTTPMethod,
        path: String,
        with parameters: Parameters? = nil
    ) async throws -> Response {
        try await withCheckedThrowingContinuation { continuation in
            request(method: method, path: path, with: parameters) { result in
                continuation.resume(with: result)
            }
        }
    }
    
    @discardableResult
    private static func request<Response: Decodable>(
        method: HTTPMethod,
        path: String,
        with parameters: [String: Any]? = nil
    ) async throws -> Response {
        try await withCheckedThrowingContinuation { continuation in
            request(method: method, path: path, with: parameters) { result in
                continuation.resume(with: result)
            }
        }
    }
    
    @discardableResult
    private static func request<Response>(
        _ request: DataRequest,
        method: HTTPMethod,
        url: String,
        queue: DispatchQueue,
        completion: @escaping (MixinAPI.Result<Response>) -> Void
    ) -> Request {
        request.validate(statusCode: 200...299)
            .responseDecodable(of: ResponseObject<Response>.self, queue: queue) { response in
                let result: MixinAPI.Result<Response>
                switch response.result {
                case .success(let response):
                    if let data = response.data {
                        result = .success(data)
                    } else if let error = response.error {
                        result = .failure(.response(error))
                    } else if Response.self == Empty.self {
                        result = .success(Empty.value as! Response)
                    } else {
                        result = .failure(.emptyResponse)
                    }
                case .failure(let error):
                    result = .failure(.httpTransport(error))
                }
                switch result {
                case .success:
                    if let metrics = response.metrics, metrics.taskInterval.duration > 1 {
                        let total = String(format: "%.2f", metrics.taskInterval.duration)
                        // From request sent to first response byte, including one network round trip
                        let server: String
                        if let transaction = metrics.transactionMetrics.last,
                           let requestEnd = transaction.requestEndDate,
                           let responseStart = transaction.responseStartDate
                        {
                            server = String(format: "%.2f", responseStart.timeIntervalSince(requestEnd)) + "s"
                        } else {
                            server = "unknown"
                        }
                        Logger.route.warn(
                            category: "RouteAPI",
                            message: "\(method.rawValue) \(url) took \(total)s, server: \(server)",
                        )
                    }
                case .failure(.httpTransport(.explicitlyCancelled)):
                    break
                case .failure(let error):
                    Logger.route.error(
                        category: "RouteAPI",
                        message: "\(method.rawValue) \(url) failed: \(error)",
                    )
                }
                completion(result)
            }
    }
    
}
