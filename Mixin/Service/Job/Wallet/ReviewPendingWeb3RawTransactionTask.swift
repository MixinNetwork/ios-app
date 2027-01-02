import Foundation
import MixinClient

struct ReviewPendingWeb3RawTransactionTask: WalletTask {
    
    let walletID: String
    
    var key: String {
        "review-pending-Web3RawTxn-\(walletID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        let logger = session.client.logs.web3
        var transactions = try await store.rawTransactions.pendingRawTransactions(walletID: walletID)
        while !transactions.isEmpty {
            logger.debug(category: "ReviewPendingWeb3RawTxn", message: "\(transactions.count) raw txns to review")
            for transaction in transactions {
                try Task.checkCancellation()
                do {
                    if transaction.isGaslessSponsorTransaction {
                        try await reviewGaslessSponsorTransaction(transaction, in: session)
                    } else {
                        try await reviewNativeTransaction(
                            transaction,
                            utxoOutputIDsOccupiedByOtherTransactions: Set(
                                transactions.compactMap { (tx) -> [String]? in
                                    guard tx.hash != transaction.hash else {
                                        return nil
                                    }
                                    if tx.chainID == ChainID.bitcoin {
                                        do {
                                            return try Bitcoin.decode(transaction: tx.raw).inputs.map(\.outputID)
                                        } catch {
                                            logger.error(category: "ReviewPendingWeb3RawTxn", message: "Decode btc txn: \(error)")
                                            return nil
                                        }
                                    } else if tx.chainID == ChainID.pearl {
                                        do {
                                            return try Pearl.decode(transaction: tx.raw).inputs.map(\.outputID)
                                        } catch {
                                            logger.error(category: "ReviewPendingWeb3RawTxn", message: "Decode pearl txn: \(error)")
                                            return nil
                                        }
                                    } else {
                                        return nil
                                    }
                                }.flatMap { $0 }
                            ),
                            in: session,
                        )
                    }
                } catch {
                    if MixinClientError.isLifecycleInterruption(error) {
                        throw error
                    }
                    // Leave failed raw txn to next loop
                    logger.error(category: "ReviewPendingWeb3RawTxn", message: "\(transaction.hash):\n\(error)")
                }
            }
            try await Task.sleep(for: .seconds(3))
            transactions = try await store.rawTransactions.pendingRawTransactions(walletID: walletID)
        }
        logger.info(category: "ReviewPendingWeb3RawTxn", message: "Ended")
    }
    
    private func reviewGaslessSponsorTransaction(
        _ rawTransaction: Web3RawTransaction,
        in session: SignedInSession,
    ) async throws {
        let store = session.web3Store
        let logger = session.client.logs.web3
        let sponsorTxID = rawTransaction.hash
        let tx = try await session.route.web3.gaslessTransaction(id: sponsorTxID)
        try Task.checkCancellation()
        switch tx.state.knownCase {
        case .failed:
            logger.info(category: "ReviewPendingWeb3RawTxn", message: "Gasless tx failed, updating to not found: \(sponsorTxID)")
            try await store.rawTransactions.deleteRawTransaction(hash: sponsorTxID) { db in
                try Web3Store.Transactions.setTransactionStatusNotFound(
                    hash: sponsorTxID,
                    chainID: rawTransaction.chainID,
                    address: rawTransaction.account,
                    in: db,
                )
            }
        case .done:
            if let broadcastTxHash = tx.broadcastTxHash, !broadcastTxHash.isEmpty {
                logger.info(category: "ReviewPendingWeb3RawTxn", message: "Got broadcast tx hash for \(sponsorTxID)")
                try await store.transactions.updateGaslessSponsorTransaction(
                    sponsorTxID: sponsorTxID,
                    chainID: rawTransaction.chainID,
                    address: rawTransaction.account,
                    broadcastTxHash: broadcastTxHash,
                ) { db in
                    try Web3Store.RawTransactions.updateGaslessSponsorTransaction(
                        sponsorTxID: sponsorTxID,
                        broadcastTxHash: broadcastTxHash,
                        in: db,
                    )
                }
            } else {
                logger.warning(category: "ReviewPendingWeb3RawTxn", message: "Missing broadcast tx hash")
            }
        case .pending, .processing:
            logger.info(category: "ReviewPendingWeb3RawTxn", message: "Still waiting for broadcast tx hash")
        case .none:
            logger.error(category: "ReviewPendingWeb3RawTxn", message: "Unknown gasless state: \(tx.state.rawValue)")
        }
    }
    
    private func reviewNativeTransaction(
        _ rawTransaction: Web3RawTransaction,
        utxoOutputIDsOccupiedByOtherTransactions: @autoclosure () -> Set<String>,
        in session: SignedInSession,
    ) async throws {
        let store = session.web3Store
        let logger = session.client.logs.web3
        let transaction = try await session.route.web3.transaction(
            chainID: rawTransaction.chainID,
            hash: rawTransaction.hash,
        )
        try Task.checkCancellation()
        switch transaction.state.knownCase {
        case .pending:
            // Leave pending raw txn to next loop
            logger.debug(category: "ReviewPendingWeb3RawTxn", message: "Txn still pending \(transaction.hash)")
        case .notFound where rawTransaction.chainID == ChainID.bitcoin:
            logger.info(category: "ReviewPendingWeb3RawTxn", message: "BTC Txn not found \(rawTransaction.hash)")
            let outputIDsOccupiedByOtherTransactions = utxoOutputIDsOccupiedByOtherTransactions()
            try await store.rawTransactions.deleteRawTransaction(hash: rawTransaction.hash) { db in
                let txn = try Bitcoin.decode(transaction: rawTransaction.raw)
                
                // Do not delete the output if it's also used in other transactions, which possibly be RBF ones.
                // Otherwise, when `SyncWeb3OutputTask` is executed, there could be an unspent output gets inserted,
                // which should be blocked by a local record with status of 'signed'
                for input in txn.inputs where !outputIDsOccupiedByOtherTransactions.contains(input.outputID) {
                    try Web3Store.Outputs.delete(id: input.outputID, in: db)
                    logger.info(category: "ReviewPendingWeb3RawTxn", message: "Delete BTC Input: <id: \(input.outputID), Txid: \(input.txid), vout: \(input.vout)>")
                }
                for (vout, output) in txn.outputs.enumerated() where output.address == rawTransaction.account {
                    let id = Web3Output.bitcoinOutputID(txid: rawTransaction.hash, vout: vout)
                    try Web3Store.Outputs.delete(id: id, in: db)
                    logger.info(category: "ReviewPendingWeb3RawTxn", message: "Delete BTC Output: <id: \(id), Txid: \(rawTransaction.hash), vout: \(vout)>")
                }
                try Web3Store.Transactions.setTransactionStatusNotFound(
                    hash: rawTransaction.hash,
                    chainID: rawTransaction.chainID,
                    address: rawTransaction.account,
                    in: db,
                )
            }
            try await syncOutputs(assetID: AssetID.btc, in: session)
        case .notFound where rawTransaction.chainID == ChainID.pearl:
            logger.info(category: "ReviewPendingWeb3RawTxn", message: "Pearl Txn not found \(rawTransaction.hash)")
            let outputIDsOccupiedByOtherTransactions = utxoOutputIDsOccupiedByOtherTransactions()
            try await store.rawTransactions.deleteRawTransaction(hash: rawTransaction.hash) { db in
                let txn = try Pearl.decode(transaction: rawTransaction.raw)
                
                for input in txn.inputs where !outputIDsOccupiedByOtherTransactions.contains(input.outputID) {
                    try Web3Store.Outputs.delete(id: input.outputID, in: db)
                    logger.info(category: "ReviewPendingWeb3RawTxn", message: "Delete Pearl Input: <id: \(input.outputID), Txid: \(input.txid), vout: \(input.vout)>")
                }
                for (vout, output) in txn.outputs.enumerated() where output.address == rawTransaction.account {
                    let id = Web3Output.pearlOutputID(txid: rawTransaction.hash, vout: vout)
                    try Web3Store.Outputs.delete(id: id, in: db)
                    logger.info(category: "ReviewPendingWeb3RawTxn", message: "Delete Pearl Output: <id: \(id), Txid: \(rawTransaction.hash), vout: \(vout)>")
                }
                try Web3Store.Transactions.setTransactionStatusNotFound(
                    hash: rawTransaction.hash,
                    chainID: rawTransaction.chainID,
                    address: rawTransaction.account,
                    in: db,
                )
            }
            try await syncOutputs(assetID: AssetID.pearl, in: session)
        case .notFound, .failed, .success, .none:
            // Delete not pending raw txn
            logger.info(category: "ReviewPendingWeb3RawTxn", message: "Delete tx \(rawTransaction.hash), state: \(transaction.state.rawValue). Returned hash: \(transaction.hash), chainID: \(rawTransaction.chainID)<->\(transaction.chainID), address: \(rawTransaction.account)<->\(transaction.account)")
            try await store.rawTransactions.deleteRawTransaction(hash: rawTransaction.hash) { db in
                switch transaction.state.knownCase {
                case .notFound:
                    logger.info(category: "ReviewPendingWeb3RawTxn", message: "Updating to not found")
                    try Web3Store.Transactions.setTransactionStatusNotFound(
                        hash: rawTransaction.hash,
                        chainID: rawTransaction.chainID,
                        address: rawTransaction.account,
                        in: db,
                    )
                default:
                    logger.info(category: "ReviewPendingWeb3RawTxn", message: "Not updating to not found")
                }
            }
        }
    }
    
    private func syncOutputs(
        assetID: String,
        in session: SignedInSession,
    ) async throws {
        // Raw transactions are matched by address, which a watch wallet may share with a signing one.
        let wallet = try await session.web3Store.wallets.wallet(id: walletID)
        switch wallet?.category.knownCase {
        case .classic, .importedMnemonic, .importedPrivateKey:
            session.managedTasks.submit(SyncWeb3OutputTask(walletID: walletID, assetID: assetID))
        case .watchAddress, .none:
            break
        }
    }
    
}
