import Foundation
import StoreKit
import MixinClient

@MainActor
final class MembershipTransactionProcessor {
    
    var onStatusChange: (() -> Void)?
    
    private weak var session: SignedInSession?
    
    private var unfinished: Task<Void, Never>?
    private var processing: [UInt64: Task<Void, Never>] = [:]
    private var finished: Set<UInt64> = []
    
    var isInvalidated: Bool {
        session == nil
    }
    
    var isRunning: Bool {
        !processing.isEmpty
    }
    
    init(session: SignedInSession) {
        self.session = session
    }
    
    func resumeUnfinished() {
        guard !isInvalidated, unfinished == nil else {
            return
        }
        unfinished = Task { [weak self] in
            defer { self?.unfinished = nil }
            for await result in Transaction.unfinished {
                guard !Task.isCancelled, let self else {
                    return
                }
                guard case let .verified(transaction) = result else {
                    continue
                }
                handle(verifiedTransaction: transaction)
            }
        }
    }
    
    func invalidate() {
        session = nil
        onStatusChange = nil
        unfinished?.cancel()
        unfinished = nil
        for task in processing.values {
            task.cancel()
        }
        processing.removeAll()
    }
    
    @discardableResult
    func handle(verifiedTransaction transaction: Transaction) -> Task<Void, Never>? {
        guard transaction.revocationDate == nil, !transaction.isUpgraded else {
            return nil
        }
        if let expiration = transaction.expirationDate, expiration < Date() {
            return nil
        }
        guard let orderID = transaction.appAccountToken else {
            return nil
        }
        let transactionID = transaction.id
        guard !isInvalidated, !finished.contains(transactionID) else {
            return nil
        }
        // Purchase results, updates and unfinished transactions can deliver the same purchase.
        if let task = processing[transactionID] {
            return task
        }
        let task = Task { [weak self] in
            defer {
                self?.processing[transactionID] = nil
                if self?.isRunning == false {
                    self?.onStatusChange?()
                }
            }
            let id = orderID.uuidString.lowercased()
            while !Task.isCancelled, let client = self?.session?.client {
                do {
                    let order = try await client.http.membershipOrder(id: id)
                    try Task.checkCancellation()
                    guard order.orderID == orderID else {
                        return
                    }
                    switch order.status.knownCase {
                    case .initial:
                        try await Task.sleep(for: .seconds(5))
                        continue
                    case .paid:
                        try await Task.sleep(for: .seconds(10))
                        try Task.checkCancellation()
                        guard let session = self?.session else {
                            return
                        }
                        session.managedTasks.submit(RefreshAccountTask())
                        try await client.storeMembershipOrders([order])
                    case .cancel, .expired, .failed, .refund:
                        client.logs.general.error(category: "IAP", message: "Order \(id): \(order.status)")
                    case .none:
                        return
                    }
                    guard !Task.isCancelled, let self, !isInvalidated else {
                        return
                    }
                    finished.insert(transactionID)
                    await transaction.finish()
                    return
                } catch where MixinClientError.isLifecycleInterruption(error) {
                    return
                } catch HTTPClient.HTTPClientError.response(.forbidden) {
                    // A different Mixin account may own this order. Leave it for that session.
                    return
                } catch let error as HTTPClient.HTTPClientError where error.worthRetrying {
                    client.logs.general.error(category: "IAP", message: "Order \(id): \(error)")
                    try? await Task.sleep(for: .seconds(5))
                } catch {
                    client.logs.general.error(category: "IAP", message: "Order \(id): \(error)")
                    return
                }
            }
        }
        processing[transactionID] = task
        if processing.count == 1 {
            onStatusChange?()
        }
        return task
    }
    
}
