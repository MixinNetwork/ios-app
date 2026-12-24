import Foundation
import MixinClient

struct RecoverRawTransactionTask: WalletTask {
    
    let key = "recover-raw-tx"
    
    func run(in session: SignedInSession) async throws {
        let client = session.client
        while !Task.isCancelled {
            let pending = try await client.pendingPayment()
            guard let payment = pending.first else {
                return
            }
            do {
                do {
                    _ = try await client.http.transaction(id: payment.requestID)
                } catch HTTPClient.HTTPClientError.response(.notFound) {
                    try Task.checkCancellation()
                    let requests = pending.map { TransactionRequest(id: $0.requestID, raw: $0.rawTransaction) }
                    try await client.http.postTransaction(requests: requests)
                }
                try await client.markTransactionsSigned(requestIDs: pending.map(\.requestID))
            } catch {
                if MixinClientError.isLifecycleInterruption(error) {
                    throw error
                }
                client.logs.reportWalletError(error, category: "RecoverRawTransaction")
                try await Task.sleep(for: .seconds(3))
            }
        }
    }
    
}
