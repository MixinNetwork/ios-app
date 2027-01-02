import Foundation
import MixinClient
import MixinStorage

@MainActor
final class CommonWalletPendingTransactionLoader {
    
    private let session: SignedInSession
    private let walletID: String
    private let walletCategory: Web3Wallet.Category?
    
    init(session: SignedInSession, wallet: Web3Wallet) {
        self.session = session
        self.walletID = wallet.walletID
        self.walletCategory = wallet.category.knownCase
    }
    
    func start() {
        session.managedTasks.submit(ReviewPendingWeb3RawTransactionTask(walletID: walletID))
        Task { [session, walletID] in
            let task = ReviewPendingWeb3TransactionTask(walletID: walletID)
            await session.client.managedTaskQueue.enqueue(task, in: session)
        }
        switch walletCategory {
        case .classic, .importedMnemonic, .importedPrivateKey:
            session.managedTasks.submit(SyncWeb3OutputTask(walletID: walletID, assetID: AssetID.btc))
            session.managedTasks.submit(SyncWeb3OutputTask(walletID: walletID, assetID: AssetID.pearl))
        case .watchAddress, .none:
            // Balances of these wallets come from the token response. Syncing outputs would overwrite them.
            break
        }
    }
    
    func stop() {
        Task { [session, walletID] in
            let key = ReviewPendingWeb3TransactionTask(walletID: walletID).key
            await session.client.managedTaskQueue.cancel(key: key)
        }
    }
    
}
