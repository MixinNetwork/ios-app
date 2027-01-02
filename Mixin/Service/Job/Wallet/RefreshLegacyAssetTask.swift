import Foundation
import MixinClient

struct RefreshLegacyAssetTask: WalletTask {
    
    private static let snapshotLimit = 200
    
    let assetID: String
    
    var key: String {
        "refresh-legacy-asset-\(assetID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let client = session.client
        defer {
            if !Task.isCancelled {
                session.managedTasks.submit(RefreshFiatRatesTask())
            }
        }
        
        let asset: Asset = try await client.http.legacyAsset(id: assetID)
        try Task.checkCancellation()
        try await client.saveLegacyAssets([asset])
        
        let chain = try await Chain(client.http.networkChains(id: asset.chainId))
        try Task.checkCancellation()
        try await client.chains.save(chain)
        try await session.web3Store.chains.save([chain])
        
        let snapshots: [Snapshot] = try await client.http.legacySnapshots(
            assetID: assetID,
            limit: Self.snapshotLimit,
        )
        try Task.checkCancellation()
        try await client.saveLegacySnapshots(snapshots)
    }
    
}
