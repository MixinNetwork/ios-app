import Foundation
import MixinClient

@MainActor
final class PendingTradeOrderLoader {
    
    @MainActor
    protocol Delegate: AnyObject {
        func pendingSwapOrder(_ loader: PendingTradeOrderLoader, didLoad orders: [TradeOrder]) async throws
    }
    
    enum Behavior {
        
        // Load periodically until manually paused
        case watchOpeningLimitOrders(walletID: String)
        
        // Load these orders periodically until all of them are closed
        case watchOrders(orderIDs: [String])
        
        // Load the order periodically until closed
        case watchOrder(id: String, type: TradeOrder.OrderType)
        
    }
    
    let refreshInterval: TimeInterval = 3
    
    weak var delegate: Delegate?
    
    private let session: SignedInSession
    
    private var behavior: Behavior
    private var task: Task<Void, Never>?
    
    init(session: SignedInSession, behavior: Behavior) {
        self.session = session
        self.behavior = behavior
    }
    
    deinit {
        task?.cancel()
    }
    
    func start(after timeInterval: TimeInterval) {
        guard task == nil else {
            return
        }
        task = Task { [weak self, session, behavior, refreshInterval] in
            let store = session.web3Store.orders
            let spot = session.route.spot
            var behavior = behavior
            do {
                let local: [TradeOrder]
                switch behavior {
                case .watchOpeningLimitOrders(let walletID):
                    local = try await store.openOrders(walletID: walletID, type: .limit)
                case .watchOrders(let ids):
                    local = try await store.orders(ids: ids)
                case .watchOrder:
                    local = []
                }
                if let self, !Task.isCancelled {
                    try await self.delegate?.pendingSwapOrder(self, didLoad: local)
                }
            } catch {
                session.client.logs.general.debug(category: "PendingTradeOrderLoader", message: "\(error)")
            }
            var delay = timeInterval
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(delay))
                    let orders: [TradeOrder]
                    switch behavior {
                    case .watchOpeningLimitOrders(let walletID):
                        let refresh = SyncWeb3OrdersTask(walletID: walletID, refreshOpen: true)
                        session.managedTasks.submit(refresh)
                        orders = try await store.openOrders(walletID: walletID, type: .limit)
                    case .watchOrders(let ids):
                        orders = try await spot.tradeOrders(ids: ids)
                    case let .watchOrder(id, type):
                        let order = switch type {
                        case .swap:
                            try await spot.swapOrder(id: id)
                        case .limit:
                            try await spot.limitOrder(id: id)
                        }
                        orders = [order]
                    }
                    try Task.checkCancellation()
                    switch behavior {
                    case .watchOrders, .watchOrder:
                        if !orders.isEmpty {
                            try await store.save(orders: orders, alongsideTransaction: nil)
                        }
                    case .watchOpeningLimitOrders:
                        break
                    }
                    guard let self, !Task.isCancelled else {
                        return
                    }
                    try await self.delegate?.pendingSwapOrder(self, didLoad: orders)
                    switch behavior {
                    case .watchOrders, .watchOrder:
                        let openIDs = orders.filter { TradeOrder.State(rawValue: $0.state)?.isOpen == true }.map(\.orderID)
                        guard !openIDs.isEmpty else {
                            self.task = nil
                            return
                        }
                        if case .watchOrders = behavior {
                            behavior = .watchOrders(orderIDs: openIDs)
                            self.behavior = behavior
                        }
                    case .watchOpeningLimitOrders:
                        break
                    }
                } catch {
                    if !Task.isCancelled {
                        session.client.logs.general.debug(category: "PendingTradeOrderLoader", message: "\(error)")
                    }
                }
                delay = refreshInterval
            }
        }
    }
    
    func pause() {
        task?.cancel()
        task = nil
    }
    
}
