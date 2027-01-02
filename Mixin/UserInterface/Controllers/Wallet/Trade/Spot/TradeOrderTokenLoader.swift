import MixinClient

struct TradeOrderTokenLoader: Sendable {
    
    private let userDatabase: any UserDatabaseExecutor
    private let web3Tokens: Web3Store.Tokens
    
    init(session: SignedInSession) {
        self.userDatabase = session.client
        self.web3Tokens = session.web3Store.tokens
    }
    
    func tradeOrderTokens(orders: [TradeOrder]) async throws -> [String: TradeOrder.Token] {
        let ids = Set(orders.flatMap { [$0.payAssetID, $0.receiveAssetID] })
        return try await tradeOrderTokens(assetIDs: ids)
    }
    
    func tradeOrderTokens(assetIDs: Set<String>) async throws -> [String: TradeOrder.Token] {
        let items = try await userDatabase.tokenItems(with: assetIDs)
        var tokens = Dictionary(uniqueKeysWithValues: items.map { ($0.assetID, TradeOrder.Token(item: $0)) })
        for id in assetIDs where tokens[id] == nil {
            tokens[id] = try await web3Tokens.tradeOrderToken(id: id)
        }
        return tokens
    }
    
}
