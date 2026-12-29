import Foundation
import GRDB
import MixinClient
import MixinFoundation
import TIP
import MixinStorage

final class AtomicInvoicePaymentOperation: InvoicePaymentOperation {
    
    enum OperationError: Error, LocalizedError {
        
        case sign(NSError?)
        case buildTx(Error?)
        case missingTransactionResponse
        case inconsistentBroadcast
        case decodeExtra
        
        var errorDescription: String? {
            switch self {
            case .sign(let error):
                error?.localizedDescription ?? "Null signature"
            case .buildTx(let error):
                error?.localizedDescription ?? "Null tx"
            case .missingTransactionResponse:
                "Mising tx resp"
            case .inconsistentBroadcast:
                "Inconsistent Broadcast"
            case .decodeExtra:
                "Decode Extra"
            }
        }
        
    }
    
    class Transaction: InvoicePaymentOperationTransaction {
        
        let entry: Invoice.Entry
        let token: MixinTokenItem
        let outputCollection: UTXOService.OutputCollection
        
        init(
            entry: Invoice.Entry,
            token: MixinTokenItem,
            outputCollection: UTXOService.OutputCollection
        ) {
            self.entry = entry
            self.token = token
            self.outputCollection = outputCollection
        }
        
    }
    
    private class VerifyTransaction: Transaction {
        
        let changeGhostKey: GhostKey
        let kernelTransaction: KernelTx
        let verifyRequest: TransactionRequest
        
        init(
            changeGhostKey: GhostKey,
            kernelTransaction: KernelTx,
            verifyRequest: TransactionRequest,
            transaction tx: Transaction
        ) {
            self.changeGhostKey = changeGhostKey
            self.kernelTransaction = kernelTransaction
            self.verifyRequest = verifyRequest
            super.init(
                entry: tx.entry,
                token: tx.token,
                outputCollection: tx.outputCollection
            )
        }
        
    }
    
    private class SignedTransaction: VerifyTransaction {
        
        let changeOutput: Output?
        let signedKernelTransaction: KernelTx
        let rawTransaction: RawTransaction
        let snapshot: SafeSnapshot
        let trace: Trace?
        
        init(
            changeOutput: Output?,
            signedKernelTransaction: KernelTx,
            rawTransaction: RawTransaction,
            snapshot: SafeSnapshot,
            trace: Trace?,
            transaction tx: VerifyTransaction
        ) {
            self.changeOutput = changeOutput
            self.signedKernelTransaction = signedKernelTransaction
            self.rawTransaction = rawTransaction
            self.snapshot = snapshot
            self.trace = trace
            super.init(
                changeGhostKey: tx.changeGhostKey,
                kernelTransaction: tx.kernelTransaction,
                verifyRequest: tx.verifyRequest,
                transaction: tx
            )
        }
        
    }
    
    let session: SignedInSession
    
    let destination: Payment.TransferDestination
    let transactions: [Transaction]
    let memo: TransferExtra?
    
    init(
        session: SignedInSession,
        destination: Payment.TransferDestination,
        transactions: [Transaction],
        memo: TransferExtra?,
    ) {
        self.session = session
        self.destination = destination
        self.transactions = transactions
        self.memo = memo
    }
    
    func start(pin: String) async throws {
        let tip = session.tip
        // Early exit if PIN is wrong
        let spendKey = try await tip.spendPriv(pin: pin).hexEncodedString()
        
        let senderID = session.client.userID
        var error: NSError?
        
        var verifyTransactions: [VerifyTransaction] = []
        for (index, transaction) in transactions.enumerated() {
            let entry = transaction.entry
            let destination: Payment.TransferDestination = if entry.isStorage {
                .storageFeeReceiver
            } else {
                self.destination
            }
            let amount = entry.amount
            let kernelAssetID = transaction.token.kernelAssetID
            let traceID = entry.traceID
            let inputsData = try transaction.outputCollection.encodeAsInputData()
            
            let ghostKeyRequests = switch destination {
            case let .user(opponent):
                GhostKeyRequest.contactTransfer(receiverIDs: [opponent.userId], senderIDs: [senderID], traceID: traceID)
            case let .multisig(_, receivers):
                GhostKeyRequest.contactTransfer(receiverIDs: receivers.map(\.userId), senderIDs: [senderID], traceID: traceID)
            case .mainnet:
                GhostKeyRequest.mainnetAddressTransfer(senderID: senderID, traceID: traceID)
            }
            let ghostKeys = try await session.client.http.ghostKeys(requests: ghostKeyRequests)
            
            let receiverGhostKey = ghostKeys.first!
            let receiverKeys = receiverGhostKey.keys.joined(separator: ",")
            let receiverMask = receiverGhostKey.mask
            
            let changeGhostKey = ghostKeys.last!
            let changeKeys = changeGhostKey.keys.joined(separator: ",")
            let changeMask = changeGhostKey.mask
            
            let references = entry.references.map { reference in
                switch reference {
                case let .index(index):
                    verifyTransactions[index].kernelTransaction.hash
                case let .hash(hash):
                    hash
                }
            }.joined(separator: ",")
            
            let tx: KernelTx?
            switch destination {
            case .user:
                guard let extra = String(data: entry.extra, encoding: .utf8) else {
                    throw OperationError.decodeExtra
                }
                tx = KernelBuildTx(
                    kernelAssetID,
                    amount,
                    1,
                    receiverKeys,
                    receiverMask,
                    inputsData,
                    changeKeys,
                    changeMask,
                    extra,
                    references,
                    &error
                )
            case let .multisig(threshold, _):
                guard let extra = String(data: entry.extra, encoding: .utf8) else {
                    throw OperationError.decodeExtra
                }
                tx = KernelBuildTx(
                    kernelAssetID,
                    amount,
                    threshold,
                    receiverKeys,
                    receiverMask,
                    inputsData,
                    changeKeys,
                    changeMask,
                    extra,
                    references,
                    &error
                )
            case let .mainnet(thresold, address):
                tx = KernelBuildTxToKernelAddress(
                    kernelAssetID,
                    amount,
                    thresold,
                    address,
                    inputsData,
                    changeKeys,
                    changeMask,
                    entry.extra.hexEncodedString(),
                    references,
                    &error
                )
            }
            guard let tx, error == nil else {
                throw OperationError.buildTx(error)
            }
            let verifyRequest = TransactionRequest(id: traceID, raw: tx.raw)
            
            let verifyTransaction = VerifyTransaction(
                changeGhostKey: changeGhostKey,
                kernelTransaction: tx,
                verifyRequest: verifyRequest,
                transaction: transaction
            )
            verifyTransactions.append(verifyTransaction)
            session.client.logs.general.info(category: "Transfer", message: "Tx\(index) built")
        }
        
        let verifyRequests = verifyTransactions.map(\.verifyRequest)
        session.client.logs.general.info(category: "Transfer", message: "Will verify: \(verifyRequests.map(\.id))")
        let verifyResponses = try await session.client.http.requestTransaction(requests: verifyRequests)
            .reduce(into: [:]) { result, response in
                result[response.requestID] = response
            }
        
        let now = Date().rfc3339String()
        let signedTransactions: [SignedTransaction] = try verifyTransactions.enumerated().map { (index, transaction) in
            let entry = transaction.entry
            let token = transaction.token
            guard let verifyResponse = verifyResponses[entry.traceID] else {
                throw OperationError.missingTransactionResponse
            }
            
            let outputKeys = try transaction.outputCollection.encodedKeys()
            let viewKeys = verifyResponse.views.joined(separator: ",")
            let signedTx = KernelSignTx(transaction.kernelTransaction.raw, outputKeys, viewKeys, spendKey, false, &error)
            guard let signedTx, error == nil else {
                throw OperationError.sign(error)
            }
            session.client.logs.general.info(category: "Transfer", message: "Tx\(index) signed")
            
            let changeOutput: Output?
            if let change = signedTx.change {
                let output = Output(
                    change: change,
                    asset: token.kernelAssetID,
                    mask: transaction.changeGhostKey.mask,
                    keys: transaction.changeGhostKey.keys,
                    lastOutput: transaction.outputCollection.lastOutput
                )
                session.client.logs.general.info(category: "Transfer", message: "Created change output: \(output.id), amount: \(change.amount)")
                changeOutput = output
            } else {
                session.client.logs.general.info(category: "Transfer", message: "No change")
                changeOutput = nil
            }
            
            session.client.logs.general.info(category: "Transfer", message: "Will sign outputs")
            let rawTransactionReceiverID: String
            let snapshotOpponentID: String
            switch destination {
            case let .user(opponent):
                rawTransactionReceiverID = opponent.userId
                snapshotOpponentID = opponent.userId
            case let .multisig(_, receivers):
                rawTransactionReceiverID = receivers.map(\.userId).joined(separator: ",")
                snapshotOpponentID = ""
            case .mainnet:
                rawTransactionReceiverID = ""
                snapshotOpponentID = ""
            }
            let rawTransaction = RawTransaction(
                requestID: entry.traceID,
                rawTransaction: signedTx.raw,
                receiverID: rawTransactionReceiverID,
                state: .unspent,
                type: .transfer,
                createdAt: now
            )
            let snapshot = SafeSnapshot(
                type: .snapshot,
                assetID: token.assetID,
                amount: "-" + entry.amount,
                userID: senderID,
                opponentID: snapshotOpponentID,
                memo: entry.extra.hexEncodedString(),
                transactionHash: signedTx.hash,
                createdAt: now,
                traceID: entry.traceID,
                inscriptionHash: nil,
                withdrawal: nil,
            )
            
            let trace: Trace? = switch destination {
            case .user, .multisig:
                Trace(
                    traceId: entry.traceID,
                    assetId: token.assetID,
                    amount: entry.amount,
                    opponentId: snapshotOpponentID,
                    destination: nil,
                    tag: nil,
                    snapshotId: snapshot.snapshotID, createdAt: now
                )
            case .mainnet:
                nil
            }
            
            return SignedTransaction(
                changeOutput: changeOutput,
                signedKernelTransaction: signedTx,
                rawTransaction: rawTransaction,
                snapshot: snapshot,
                trace: trace,
                transaction: transaction
            )
        }
        
        let allOutputIDs = transactions.map(\.outputCollection).flatMap(\.outputs).map(\.id)
        let recipientID: String?
        switch destination {
        case .user(let opponent) where opponent.isCreatedByMessenger:
            recipientID = opponent.userId
        default:
            recipientID = nil
        }
        let assets = transactions.reduce(into: [String: String]()) { result, tx in
            result[tx.token.assetID] = tx.token.kernelAssetID
        }
        let outputs = signedTransactions.compactMap(\.changeOutput)
        let traces = signedTransactions.compactMap(\.trace)
        let snapshots = signedTransactions.map(\.snapshot)
        let rawTransactions = signedTransactions.map(\.rawTransaction)
        try await session.client.signOutputs(with: allOutputIDs) { [session] db in
            for output in outputs {
                try output.save(db)
            }
            for trace in traces {
                try trace.save(db)
            }
            try session.client.savePaymentSnapshots(snapshots, db: db)
            if let recipientID {
                try session.client.insertTransferMessages(
                    for: snapshots,
                    senderID: senderID,
                    recipientID: recipientID,
                    inscriptionContent: nil,
                    createdAt: now,
                    db: db,
                ) { id in
                    session.managedTasks.submit(CreateConversationTask(conversationID: id))
                }
            }
            for transaction in rawTransactions {
                try transaction.save(db)
            }
            for (assetID, kernelAssetID) in assets {
                try session.utxoService.updateBalance(assetID: assetID, kernelAssetID: kernelAssetID, db: db)
            }
        }
        let requests = signedTransactions.map { tx in
            TransactionRequest(id: tx.entry.traceID, raw: tx.signedKernelTransaction.raw)
        }
        let ids = requests.map(\.id)
        if let partial = try await session.client.broadcast(requests: requests, checking: ids) {
            await session.markBroadcastTransactionsSigned(requestIDs: Array(partial))
            throw OperationError.inconsistentBroadcast
        }
        await session.markBroadcastTransactionsSigned(requestIDs: ids)
        NotificationCenter.default.post(onMainThread: dismissSearchNotification, object: nil)
        session.client.logs.general.info(category: "Transfer", message: "RawTx signed")
        
        session.client.userDefaults.user[.hasPerformedTransfer] = true
    }
    
}
