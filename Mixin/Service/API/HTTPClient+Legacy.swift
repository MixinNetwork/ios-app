import Foundation
import MixinClient

struct LegacyTickerResponse: Codable, Sendable {
    
    let priceBTC: String
    let priceUSD: String
    
    enum CodingKeys: String, CodingKey {
        case priceBTC = "price_btc"
        case priceUSD = "price_usd"
    }
    
}

struct LegacyPaymentResponse: Codable, Sendable {
    
    let status: String
    
}

extension HTTPClient {
    
    func legacyTicker(
        assetID: String,
        offset: String,
    ) async throws(HTTPClientError) -> LegacyTickerResponse {
        try await request(
            method: .get,
            path: "/network/ticker?asset=\(assetID)&offset=\(offset)",
        )
    }
    
    func legacyAssets<Response: Decodable & Sendable>() async throws(HTTPClientError) -> [Response] {
        try await request(method: .get, path: "/assets")
    }
    
    func legacySnapshot<Response: Decodable & Sendable>(
        id: String,
    ) async throws(HTTPClientError) -> Response {
        try await request(method: .get, path: "/snapshots/\(id)")
    }
    
    func legacySnapshots<Response: Decodable & Sendable>(
        assetID: String,
        limit: Int,
    ) async throws(HTTPClientError) -> [Response] {
        try await request(method: .get, path: "/snapshots?limit=\(limit)&asset=\(assetID)")
    }
    
    func legacyTrace<Response: Decodable & Sendable>(
        traceID: String,
    ) async throws(HTTPClientError) -> Response {
        try await request(method: .get, path: "/snapshots/trace/\(traceID)")
    }
    
    func legacyPayment(
        parameters: [String: String],
    ) async throws(HTTPClientError) -> LegacyPaymentResponse {
        try await request(
            method: .post,
            path: "/payments",
            body: parameters,
        )
    }
    
    func legacyTransfer<Response: Decodable & Sendable>(
        assetID: String,
        opponentID: String,
        amount: String,
        memo: String,
        encryptedPIN: String,
        traceID: String,
    ) async throws(HTTPClientError) -> Response {
        try await request(
            method: .post,
            path: "/transfers",
            body: [
                "asset_id": assetID,
                "opponent_id": opponentID,
                "amount": amount,
                "memo": memo,
                "pin_base64": encryptedPIN,
                "trace_id": traceID,
            ],
        )
    }
    
    func legacyCreateTransaction<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        body: Body,
    ) async throws(HTTPClientError) -> Response {
        try await request(
            method: .post,
            path: "/transactions",
            body: body,
        )
    }
    
    func legacyCancelMultisig(id: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(method: .post, path: "/multisigs/\(id)/cancel")
    }
    
    func legacySignMultisig(id: String, encryptedPIN: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/multisigs/\(id)/sign",
            body: ["pin_base64": encryptedPIN],
        )
    }
    
    func legacyUnlockMultisig(id: String, encryptedPIN: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/multisigs/\(id)/unlock",
            body: ["pin_base64": encryptedPIN],
        )
    }
    
    func legacyCancelCollectible(id: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(method: .post, path: "/collectibles/requests/\(id)/cancel")
    }
    
    func legacySignCollectible(id: String, encryptedPIN: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/collectibles/requests/\(id)/sign",
            body: ["pin_base64": encryptedPIN],
        )
    }
    
    func legacyUnlockCollectible(id: String, encryptedPIN: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/collectibles/requests/\(id)/unlock",
            body: ["pin_base64": encryptedPIN],
        )
    }
    
}
