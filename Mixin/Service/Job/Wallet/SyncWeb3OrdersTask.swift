import Foundation
import MixinClient

struct SyncWeb3OrdersTask: WalletTask {
    
    let walletID: String
    let refreshOpen: Bool
    
    var key: String {
        "sync-web3-orders-\(walletID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let store = session.web3Store
        let limit = 300
        var offset = try await store.properties.orderOffset(walletID: walletID)
        while true {
            let orders = try await session.route.spot.tradeOrders(
                walletID: walletID,
                limit: limit,
                offset: offset,
                state: nil,
            )
            try Task.checkCancellation()
            guard let next = orders.last?.createdAt else {
                break
            }
            try await store.orders.save(orders: orders) { db in
                try Web3Store.Properties.setOrderOffset(next, forWalletWithID: walletID, in: db)
            }
            guard orders.count == limit, next != offset else {
                break
            }
            offset = next
        }
        if refreshOpen {
            let ids = try await store.orders.openOrderIDs(walletID: walletID)
            if !ids.isEmpty {
                let orders = try await session.route.spot.tradeOrders(ids: ids)
                try Task.checkCancellation()
                try await store.orders.save(orders: orders, alongsideTransaction: nil)
            }
        }
    }
    
}
