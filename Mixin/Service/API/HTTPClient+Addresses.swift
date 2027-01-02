import Foundation
import MixinClient

extension HTTPClient {
    
    func lightningPayment(url: String) async throws(HTTPClientError) -> LightningPaymentResponse {
        try await request(
            method: .post,
            path: "/payments",
            body: ["asset_id": AssetID.lightningBTC, "raw_payment_url": url],
        )
    }
    
    func assetPrecision(assetID: String) async throws(HTTPClientError) -> Int {
        struct Asset: Decodable {
            let precision: Int
        }
        let asset: Asset = try await request(method: .get, path: "/assets/\(assetID)")
        return asset.precision
    }
    
    func checkAddress(
        chainID: String,
        assetID: String,
        destination: String,
        tag: String?,
        skippingTag: Bool,
    ) async throws(HTTPClientError) -> AddressResponse {
        var components = URLComponents()
        components.path = "/external/addresses/check"
        var items = [
            URLQueryItem(name: "asset", value: assetID),
            URLQueryItem(name: "chain", value: chainID),
            URLQueryItem(name: "destination", value: destination),
        ]
        if skippingTag {
            items.append(URLQueryItem(name: "insecureSkipTagCheck", value: "true"))
        } else if let tag, !tag.isEmpty {
            items.append(URLQueryItem(name: "tag", value: tag))
        }
        components.queryItems = items
        guard let path = components.string else {
            throw .invalidPath
        }
        return try await request(method: .get, path: path)
    }
    
    func withdrawalAddress(id: String) async throws(HTTPClientError) -> Address {
        try await request(method: .get, path: "/addresses/\(id)")
    }
    
    func withdrawalAddresses(chainID: String) async throws(HTTPClientError) -> [Address] {
        try await request(method: .get, path: "/safe/addresses?chain=\(chainID)")
    }
    
    func saveWithdrawalAddress(
        chainID: String,
        assetID: String,
        destination: String,
        tag: String,
        label: String,
        encryptedPIN: String,
    ) async throws(HTTPClientError) -> Address {
        try await request(
            method: .post,
            path: "/addresses",
            body: [
                "chain_id": chainID,
                "asset_id": assetID,
                "destination": destination,
                "tag": tag,
                "label": label,
                "pin_base64": encryptedPIN,
            ],
        )
    }
    
    func deleteWithdrawalAddress(id: String, encryptedPIN: String) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(
            method: .post,
            path: "/addresses/\(id)/delete",
            body: ["pin_base64": encryptedPIN],
        )
    }
    
}
