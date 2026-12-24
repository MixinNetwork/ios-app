import Foundation
import MixinClient

struct ReviewPendingWeb3RawTransactionTask: WalletTask {
    
    let walletID: String
    
    var key: String {
        "review-web3-raw-\(walletID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        while !Task.isCancelled {
            let transactions = try await store.rawTransactions.pendingRawTransactions(walletID: walletID)
            guard !transactions.isEmpty else {
                return
            }
            for raw in transactions {
                try Task.checkCancellation()
                do {
                    let notFound: Bool
                    if raw.isGaslessSponsorTransaction {
                        let sponsor = try await session.route.web3.gaslessTransaction(id: raw.hash)
                        switch sponsor.state.knownCase {
                        case .failed:
                            notFound = true
                        case .done:
                            if let hash = sponsor.broadcastTxHash, !hash.isEmpty {
                                try await store.transactions.updateGaslessSponsorTransaction(
                                    sponsorTxID: raw.hash,
                                    chainID: raw.chainID,
                                    address: raw.account,
                                    broadcastTxHash: hash,
                                ) { db in
                                    try Web3Store.RawTransactions.updateGaslessSponsorTransaction(
                                        sponsorTxID: raw.hash,
                                        broadcastTxHash: hash,
                                        in: db,
                                    )
                                }
                            }
                            continue
                        case .pending, .processing, .none:
                            continue
                        }
                    } else {
                        let transaction = try await session.route.web3.transaction(chainID: raw.chainID, hash: raw.hash)
                        guard transaction.state.knownCase != .pending else {
                            continue
                        }
                        notFound = transaction.state.knownCase == .notFound
                    }
                    try Task.checkCancellation()
                    let isBitcoin = raw.chainID == ChainID.bitcoin
                    let cleanup = notFound && (isBitcoin || raw.chainID == ChainID.pearl)
                    var ids = Set<String>()
                    if cleanup {
                        // A replacement transaction may still require these signed inputs.
                        func inputIDs(_ transaction: Web3RawTransaction) throws -> [String] {
                            if isBitcoin {
                                try Bitcoin.decode(transaction: transaction.raw).inputs.map(\.outputID)
                            } else {
                                try Pearl.decode(transaction: transaction.raw).inputs.map(\.outputID)
                            }
                        }
                        ids = try Set(inputIDs(raw))
                        for other in transactions where other.hash != raw.hash && other.chainID == raw.chainID {
                            ids.subtract(try inputIDs(other))
                        }
                        if isBitcoin {
                            let outputs = try Bitcoin.decode(transaction: raw.raw).outputs
                            for (vout, output) in outputs.enumerated() where output.address == raw.account {
                                ids.insert(Web3Output.bitcoinOutputID(txid: raw.hash, vout: vout))
                            }
                        } else {
                            let outputs = try Pearl.decode(transaction: raw.raw).outputs
                            for (vout, output) in outputs.enumerated() where output.address == raw.account {
                                ids.insert(Web3Output.pearlOutputID(txid: raw.hash, vout: vout))
                            }
                        }
                    }
                    let updatedTransaction: Web3Transaction? = try await store.rawTransactions.deleteRawTransaction(
                        hash: raw.hash,
                    ) { [ids] db in
                        for id in ids {
                            try Web3Store.Outputs.delete(id: id, in: db)
                        }
                        if notFound {
                            return try Web3Store.Transactions.setTransactionStatusNotFound(
                                hash: raw.hash,
                                chainID: raw.chainID,
                                address: raw.account,
                                in: db,
                            )
                        } else {
                            return nil
                        }
                    }
                    if let updatedTransaction {
                        await MainActor.run {
                            NotificationCenter.default.post(
                                name: Web3TransactionDAO.transactionDidUpdateNotification,
                                object: nil,
                                userInfo: [Web3TransactionDAO.UserInfoKey.transactions: [updatedTransaction]],
                            )
                        }
                    }
                    if cleanup {
                        let assetID = isBitcoin ? AssetID.btc : AssetID.pearl
                        session.managedTasks.submit(SyncWeb3OutputTask(walletID: walletID, assetID: assetID))
                    }
                } catch {
                    if MixinClientError.isLifecycleInterruption(error) {
                        throw error
                    }
                    try Task.checkCancellation()
                }
            }
            try await Task.sleep(for: .seconds(3))
        }
    }
    
}
