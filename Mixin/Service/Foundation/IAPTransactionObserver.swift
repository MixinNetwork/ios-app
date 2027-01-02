import StoreKit

@MainActor
final class IAPTransactionObserver {
    
    private let updates: Task<Void, Never>
    
    init(sessionHost: AppSessionHost) {
        updates = Task {
            for await result in Transaction.updates {
                guard !Task.isCancelled else {
                    return
                }
                guard case let .verified(transaction) = result else {
                    continue
                }
                // StoreKit keeps transactions unfinished until a signed-in session can confirm them.
                sessionHost.signedInSession?.membershipTransactions.handle(verifiedTransaction: transaction)
            }
        }
    }
    
    deinit {
        updates.cancel()
    }
    
}
