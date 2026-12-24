import Foundation
import MixinClient

@MainActor
final class CommonWalletPendingTransactionLoader {
    
    private let session: SignedInSession
    private let walletID: String
    
    init(session: SignedInSession, walletID: String) {
        self.session = session
        self.walletID = walletID
    }
    
    func start() {
        session.managedTasks.submit(ReviewPendingWeb3RawTransactionTask(walletID: walletID))
        Task { [session, walletID] in
            let task = ReviewPendingWeb3TransactionTask(walletID: walletID)
            await session.client.managedTaskQueue.enqueue(task, in: session)
        }
        session.managedTasks.submit(SyncWeb3OutputTask(walletID: walletID, assetID: AssetID.btc))
        session.managedTasks.submit(SyncWeb3OutputTask(walletID: walletID, assetID: AssetID.pearl))
    }
    
    func stop() {
        Task { [session, walletID] in
            let key = ReviewPendingWeb3TransactionTask(walletID: walletID).key
            await session.client.managedTaskQueue.cancel(key: key)
        }
    }
    
}
