import Foundation
import MixinClient

struct RefreshTokenTask: WalletTask {
    
    let assetID: String
    
    var key: String {
        "refresh-token-\(assetID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        let client = session.client
        let token = try await client.http.safeToken(id: assetID)
        try Task.checkCancellation()
        try await client.tokens.save(token)
        let chain = try await Chain(client.http.networkChains(id: token.chainID))
        try Task.checkCancellation()
        try await client.chains.save(chain)
        try await store.chains.save([chain])
        let deposits = try await client.http.safePendingDeposits(assetID: token.assetID)
        try Task.checkCancellation()
        let snapshots = try await client.pendingSnapshots(
            from: deposits,
            token: token,
            userID: client.userID,
        )
        try await client.replaceSnapshots(pendingFor: token.assetID, with: snapshots)
    }
    
}
