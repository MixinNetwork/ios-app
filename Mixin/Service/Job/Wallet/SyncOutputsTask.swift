import Foundation
import MixinClient

struct SyncOutputsTask: WalletTask {
    
    let key = "sync-outputs"
    
    private let synchronizeOutputPageCount = 200
    
    func run(in session: SignedInSession) async throws {
        let client = session.client
        let members = try SHA3.sha3_256(Data(client.userID.utf8)).hexEncodedString()
        var sequence: Int?
        if client.userDefaults.wallet[.areOutputSequencesReloaded] {
            sequence = try await client.latestOutputSequence()
        }
        while true {
            try Task.checkCancellation()
            let outputs = try await client.http.unspentOutputs(
                members: members,
                asset: nil,
                offset: sequence,
                limit: synchronizeOutputPageCount,
            )
            guard let lastOutput = outputs.last else {
                break
            }
            let missing = try await client.missingOutputAssets(Set(outputs.map(\.asset)))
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
                    try await session.web3Store.chains.save([chain])
                }
            }
            try Task.checkCancellation()
            try await client.insertOrReplace(outputs: outputs, onConflict: .replaceIfNotSigned) { db in
                try session.utxoService.updateBalances(for: outputs, db: db)
            }
            for hash in Set(outputs.compactMap(\.inscriptionHash)) {
                session.managedTasks.submit(RefreshInscriptionTask(hash: hash))
            }
            guard outputs.count == synchronizeOutputPageCount else {
                break
            }
            if let sequence, lastOutput.sequence <= sequence {
                throw HTTPClient.HTTPClientError.response(.invalidRequestData)
            }
            sequence = lastOutput.sequence
        }
        try Task.checkCancellation()
        client.userDefaults.wallet[.areOutputSequencesReloaded] = true
    }
    
}
