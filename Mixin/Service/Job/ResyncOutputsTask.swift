import Foundation
import MixinClient

struct ResyncOutputsTask: ManagedTask {
    
    let key: String
    let priority: TaskPriority = .userInitiated
    let requirements: TaskRequirements = [.database, .keychain]
    let retryPolicy: ManagedTaskQueue.RetryPolicy = .none
    
    private let kernelAssetID: String?
    
    init(kernelAssetID: String?) {
        self.kernelAssetID = kernelAssetID
        self.key = kernelAssetID.map { "resync-outputs-\($0)" } ?? "resync-outputs"
    }
    
    func run(in session: SignedInSession) async throws {
        let client = session.client
        // The diagnostics screen blocks interaction until this finishes. Fail offline instead of waiting for connectivity.
        guard await client.managedTaskQueue.availableResources.contains(.network) else {
            throw URLError(.notConnectedToInternet)
        }
        let members = try SHA3.sha3_256(Data(client.userID.utf8)).hexEncodedString()
        let limit = 200
        var results: [MixinStorage.Output] = []
        var offset: Int?
        while true {
            let page = try await client.http.unspentOutputs(
                members: members,
                asset: kernelAssetID,
                offset: offset,
                limit: limit,
            )
            try Task.checkCancellation()
            results += page
            guard page.count == limit, let next = page.last?.sequence else {
                break
            }
            if let offset, next <= offset {
                throw HTTPClient.HTTPClientError.response(.invalidRequestData)
            }
            offset = next
        }
        let missing = try await client.missingOutputAssets(Set(results.map(\.asset)))
        if !missing.isEmpty {
            let tokens = try await client.http.safeTokens(ids: missing)
            try Task.checkCancellation()
            try await client.tokens.save(tokens)
            for id in Set(tokens.map(\.chainID)) {
                guard try await !client.chains.chainExists(id: id) else {
                    continue
                }
                let chain = try await Chain(client.http.networkChains(id: id))
                try Task.checkCancellation()
                try await client.chains.save(chain)
            }
        }
        try Task.checkCancellation()
        // Commit only after all pages arrive so a failed request preserves the local outputs.
        try await client.insertOrReplace(outputs: results, onConflict: .replaceAll(asset: kernelAssetID)) { [results] db in
            try session.utxoService.updateBalances(for: results, db: db)
        }
        if kernelAssetID == nil {
            client.userDefaults.wallet[.areOutputSequencesReloaded] = true
            for hash in Set(results.compactMap(\.inscriptionHash)) {
                try? await client.withMessaging { engine in
                    try await engine.refreshInscription(hash: hash)
                }
            }
        }
    }
    
}
