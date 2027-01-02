import Foundation
import MixinClient

struct RefreshDappsTask: ManagedTask {
    
    let key = "refresh-dapps"
    let priority: TaskPriority = .utility
    let requirements: TaskRequirements = [.network]
    let retryPolicy = ManagedTaskQueue.RetryPolicy(
        maxAttempts: 3,
        shouldRetry: { ($0 as? HTTPClient.HTTPClientError)?.worthRetrying == true },
    )
    
    func run(in session: SignedInSession) async throws {
        let updates = try await session.route.web3.dapps()
        session.client.logs.web3.info(category: "Web3Chain", message: "Loaded \(updates.count) updates")
        var rpcURLs: [String: String] = [:]
        var dapps: [String: [Web3Dapp]] = [:]
        for update in updates {
            rpcURLs[update.chainID] = update.rpcURLs
                .lazy
                .compactMap { string in
                    URL(string: string)?.absoluteString
                }
                .first
            dapps[update.chainID] = update.dapps
        }
        await MainActor.run {
            session.client.userDefaults.global[.web3RPCURL] = rpcURLs
            for chain in Web3Chain.all {
                chain.dapps = dapps[chain.chainID] ?? []
            }
        }
    }
    
}
