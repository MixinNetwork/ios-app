import Foundation
import MixinClient
import MixinFoundation
import TIP

final class NonAtomicInvoicePaymentOperation: InvoicePaymentOperation {
    
    enum OutputCollectingError: Error {
        case insufficientBalance
        case maxSpendingCountExceeded
    }
    
    enum OperationError: Error {
        case decodeExtra
        case missingHash
    }
    
    class Transaction: InvoicePaymentOperationTransaction {
        
        let entry: Invoice.Entry
        let token: MixinTokenItem
        
        init(entry: Invoice.Entry, token: MixinTokenItem) {
            self.entry = entry
            self.token = token
        }
        
    }
    
    let session: SignedInSession
    
    let destination: Payment.TransferDestination
    let transactions: [Transaction]
    let paidEntriesHash: [String]
    let memo: TransferExtra?
    
    init(
        session: SignedInSession,
        destination: Payment.TransferDestination,
        transactions: [Transaction],
        paidEntriesHash: [String],
        memo: TransferExtra?,
    ) {
        self.session = session
        self.destination = destination
        self.transactions = transactions
        self.paidEntriesHash = paidEntriesHash
        self.memo = memo
    }
    
    func start(pin: String) async throws {
        // In case of decoding failure, do it earlier to avoid partial success
        let extras: [TransferExtra] = try transactions.map { transaction in
            let entry = transaction.entry
            if entry.isStorage {
                return .hexEncoded(entry.extra.hexEncodedString())
            } else {
                if let extra = String(data: entry.extra, encoding: .utf8) {
                    return .plain(extra)
                } else {
                    throw OperationError.decodeExtra
                }
            }
        }
        
        var hashes = paidEntriesHash
        for (index, transaction) in transactions.enumerated() {
            guard index > paidEntriesHash.count - 1 else {
                session.client.logs.general.info(category: "NonAtomicInvoicePayment", message: "Skip txn \(index), hash: \(hashes[index])")
                continue
            }
            let token = transaction.token
            let entry = transaction.entry
            session.client.logs.general.info(category: "NonAtomicInvoicePayment", message: "Start txn \(index), \(entry.amount) \(token.symbol)")
            
            let spendingOutputs: UTXOService.OutputCollection
            let collectingResult = try await session.utxoService.collectAvailableOutputs(
                kernelAssetID: token.kernelAssetID,
                amount: entry.decimalAmount
            )
            switch collectingResult {
            case .success(let collection):
                spendingOutputs = collection
            case .insufficientBalance:
                throw OutputCollectingError.insufficientBalance
            case .maxSpendingCountExceeded:
                throw OutputCollectingError.maxSpendingCountExceeded
            }
            session.client.logs.general.info(category: "NonAtomicInvoicePayment", message: "Output collected, states: \(spendingOutputs.outputs.map(\.state))")
            
            let reference = entry.references.map { reference in
                switch reference {
                case let .index(index):
                    hashes[index]
                case let .hash(hash):
                    hash
                }
            }.joined(separator: ",")
            session.client.logs.general.info(category: "NonAtomicInvoicePayment", message: "Ref: \(reference)")
            let destination = entry.isStorage ? .storageFeeReceiver : self.destination
            let operation: TransferPaymentOperation = .transfer(
                session: session,
                traceID: entry.traceID,
                spendingOutputs: spendingOutputs,
                destination: destination,
                token: token,
                amount: entry.decimalAmount,
                extra: extras[index],
                reference: reference
            )
            session.client.logs.general.info(category: "NonAtomicInvoicePayment", message: "Start sub-op")
            try await operation.start(pin: pin)
            if let hash = operation.kernelTransactionHash {
                session.client.logs.general.info(category: "NonAtomicInvoicePayment", message: "Append hash: \(hash)")
                hashes.append(hash)
            } else {
                session.client.logs.general.info(category: "NonAtomicInvoicePayment", message: "Missing hash")
                throw OperationError.missingHash
            }
        }
    }
    
}
