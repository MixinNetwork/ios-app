import Foundation
import MixinClient

struct SyncWeb3TransactionTask: WalletTask {
    
    let walletID: String
    
    var key: String {
        "sync-web3txn-\(walletID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        var destinations = try await store.addresses.destinations(walletID: walletID)
        if destinations.isEmpty {
            let addresses = try await session.route.web3.addresses(walletID: walletID)
            try Task.checkCancellation()
            try await store.addresses.save(addresses: addresses)
            destinations = Set(addresses.map(\.destination))
        }
        let limit = 100
        for address in destinations {
            var offset = try await store.properties.transactionOffset(address: address)
            while true {
                try Task.checkCancellation()
                let transactions = try await session.route.web3.transactions(
                    address: address,
                    offset: offset,
                    limit: limit,
                )
                try Task.checkCancellation()
                guard let next = transactions.last?.createdAt else {
                    break
                }
                try await store.transactions.save(transactions: transactions) { db in
                    try Web3Store.Properties.setTransactionOffset(next, forAddress: address, in: db)
                }
                guard transactions.count == limit, next != offset else {
                    break
                }
                offset = next
            }
        }
    }
    
}
