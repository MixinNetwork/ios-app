import Foundation
import MixinClient

struct SyncPerpsOrdersTask: WalletTask {
    
    let walletID: String
    
    var key: String {
        "sync-perps-orders-\(walletID)"
    }
    
    func run(in session: SignedInSession) async throws {
        let limit = 100
        var offset = try await session.perpsStore.orders.latestUpdatedAt()
        while true {
            let orders = try await session.route.perps.orders(walletID: walletID, offset: offset, limit: limit)
            try Task.checkCancellation()
            try await session.perpsStore.orders.save(orders: orders)
            guard orders.count == limit, let next = orders.last?.updatedAt, next != offset else {
                break
            }
            offset = next
        }
    }
    
}
