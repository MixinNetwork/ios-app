import Foundation
import GRDB
import MixinClient

struct RefreshAllTokensTask: WalletTask {
    
    let key = "refresh-all-tokens"
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        let client = session.client
        defer {
            if !Task.isCancelled {
                session.managedTasks.submit(RefreshFiatRatesTask())
            }
        }
        let defaults = try await client.http.safeTokens()
        try Task.checkCancellation()
        try await client.tokens.save(defaults)
        let ids = try await client.read { db in
            try String.fetchSet(db, sql: "SELECT asset_id FROM tokens")
        }
        if !ids.isEmpty {
            let assets = try await client.http.safeTokens(ids: ids)
            try Task.checkCancellation()
            try await client.tokens.save(assets)
        }
        let chains = try await client.http.walletChains()
        try Task.checkCancellation()
        try await client.chains.save(chains)
        try await store.chains.save(chains)
    }
    
}
