import Foundation
import MixinClient

extension HTTPClient {
    
    enum DepositError: Error {
        case invalidSignature
    }
    
    func fiatRates() async throws(HTTPClientError) -> [String: Double] {
        struct Rate: Decodable {
            let code: String
            let rate: Double
        }
        let rates: [Rate] = try await request(method: .get, path: "/external/fiats")
        return Dictionary(rates.map { ($0.code, $0.rate) }, uniquingKeysWith: { _, last in last })
    }
    
    func searchWalletTokens(keyword: String) async throws(HTTPClientError) -> [MixinToken] {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw .invalidPath
        }
        let assets: [SafeAssetResponse] = try await request(method: .get, path: "/network/assets/search/\(encoded)")
        return assets.map(MixinToken.init).filter(\.isDisplayable)
    }
    
    func safeToken(id: String) async throws(HTTPClientError) -> MixinToken {
        let asset: SafeAssetResponse = try await request(method: .get, path: "/safe/assets/\(id)")
        return MixinToken(asset)
    }
    
    func safeTokens() async throws(HTTPClientError) -> [MixinToken] {
        let assets: [SafeAssetResponse] = try await request(method: .get, path: "/safe/assets")
        return assets.map(MixinToken.init)
    }
    
    func safeTokens(ids: Set<String>) async throws(HTTPClientError) -> [MixinToken] {
        try await safeAssets(ids: ids).map(MixinToken.init)
    }
    
    func walletChains() async throws(HTTPClientError) -> [Chain] {
        try await request(method: .get, path: "/network/chains")
    }
    
    func safeAccounts() async throws(HTTPClientError) -> [SafeAccount] {
        try await request(method: .get, path: "/safe/user_accounts")
    }
    
    func safePendingDeposits(assetID: String?) async throws(HTTPClientError) -> [SafePendingDeposit] {
        var path = "/safe/deposits"
        if let assetID {
            path.append("?asset=\(assetID)")
        }
        return try await request(method: .get, path: path)
    }
    
    func depositEntries(
        assetID: String,
        chainID: String,
        amount: String?,
    ) async throws -> [DepositEntry] {
        var body = ["chain_id": chainID, "asset_id": assetID]
        body["amount"] = amount
        let entries: [DepositEntry] = try await request(method: .post, path: "/safe/deposit/entries", body: body)
        guard entries.allSatisfy(\.isSignatureValid) else {
            throw DepositError.invalidSignature
        }
        return entries
    }
    
    func safeSnapshot(id: String) async throws(HTTPClientError) -> SafeSnapshot {
        try await request(method: .get, path: "/safe/snapshots/\(id)")
    }
    
    func historicalUSDPrice(assetID: String, offset: String) async throws(HTTPClientError) -> Decimal {
        struct Ticker: Decodable {
            enum CodingKeys: String, CodingKey {
                case price = "price_usd"
            }
            
            let price: String
        }
        
        let ticker: Ticker = try await request(method: .get, path: "/network/ticker?asset=\(assetID)&offset=\(offset)")
        return Decimal(string: ticker.price, locale: Locale(identifier: "en_US_POSIX")) ?? 0
    }
    
    func safeSnapshots(offset: String?, limit: Int) async throws(HTTPClientError) -> [SafeSnapshot] {
        var path = "/safe/snapshots?limit=\(limit)"
        if let offset {
            path += "&offset=\(offset)"
        }
        return try await request(method: .get, path: path)
    }
    
    func withdrawalFees(
        assetID: String,
        destination: String,
    ) async throws(HTTPClientError) -> [WithdrawFee] {
        try await request(method: .get, path: "/safe/assets/\(assetID)/fees?destination=\(destination)")
    }
    
}
