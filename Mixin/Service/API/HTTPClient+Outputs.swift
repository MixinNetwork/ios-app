import Foundation
import MixinClient

extension MixinToken {
    
    init(_ response: SafeAssetResponse) {
        self.init(
            assetID: response.assetID,
            kernelAssetID: response.kernelAssetID,
            symbol: response.displaySymbol,
            name: response.displayName,
            iconURL: response.iconURL,
            btcPrice: response.btcPrice,
            usdPrice: response.usdPrice,
            chainID: response.chainID,
            usdChange: response.usdChange,
            btcChange: response.btcChange,
            dust: response.dust,
            confirmations: response.confirmations,
            assetKey: response.assetKey,
            precision: response.precision,
            collectionHash: response.collectionHash,
            primitiveAssetID: response.primitiveAssetID,
        )
    }
    
}

extension Chain {
    
    init(_ response: ChainResponse) {
        self.init(
            chainID: response.chainID,
            name: response.name,
            symbol: response.symbol,
            iconURL: response.iconURL,
            threshold: response.threshold,
            withdrawalMemoPossibility: response.withdrawalMemoPossibility,
        )
    }
    
}

extension HTTPClient {
    
    func unspentOutputs(
        members: String,
        asset: String?,
        offset: Int?,
        limit: Int,
    ) async throws(HTTPClientError) -> [Output] {
        var path = "/safe/outputs?members=\(members)&threshold=1&limit=\(limit)"
        if let offset {
            path += "&offset=\(offset)"
        }
        path += "&state=unspent"
        if let asset {
            path += "&asset=\(asset)"
        }
        return try await request(method: .get, path: path)
    }
    
    func safeAssets(ids: Set<String>) async throws(HTTPClientError) -> [SafeAssetResponse] {
        try await request(method: .post, path: "/safe/assets/fetch", body: ids)
    }
    
}
