import Foundation
import MixinClient

struct ReviewPendingWeb3TransactionTask: WalletTask {
    
    let walletID: String
    
    var key: String {
        "review-pending-Web3Txn-\(walletID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        while !Task.isCancelled {
            let transactions = try await store.transactions.pendingTransactions(walletID: walletID)
            guard !transactions.isEmpty else {
                return
            }
            let hashes = transactions.map(\.transactionHash)
            let count = try await store.rawTransactions.pendingRawTransactionsCount(hashIn: hashes)
            try Task.checkCancellation()
            // Transactions with a raw transaction are handled by ReviewPendingWeb3RawTransactionTask.
            if count != transactions.count {
                session.managedTasks.submit(RefreshWeb3WalletTokenTask(walletID: walletID))
                session.managedTasks.submit(SyncWeb3TransactionTask(walletID: walletID))
            }
            try await Task.sleep(for: .seconds(3))
        }
    }
    
}
