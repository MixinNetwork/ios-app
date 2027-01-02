import Foundation
import GRDB
import MixinClient
import MixinFoundation
import TIP
import MixinStorage

final class TransferPaymentOperation {
    
    enum OperationError: Error, LocalizedError {
        
        case sign(Error?)
        case buildTx(Error?)
        case invalidTransactionResponse
        case transcodeExtra
        
        var errorDescription: String? {
            switch self {
            case .sign(let error):
                error?.localizedDescription ?? "Null signature"
            case .buildTx(let error):
                error?.localizedDescription ?? "Null tx"
            case .invalidTransactionResponse:
                "Invalid txresp"
            case .transcodeExtra:
                "Transcode Extra"
            }
        }
        
    }
    
    enum Behavior: CustomStringConvertible {
        
        case transfer
        case consolidation
        case inscription(Payment.InscriptionContext)
        case trade
        
        var description: String {
            switch self {
            case .transfer:
                "transfer"
            case .consolidation:
                "consolidation"
            case .inscription(let context):
                context.description
            case .trade:
                "trade"
            }
        }
        
    }
    
    let session: SignedInSession
    let behavior: Behavior
    let traceID: String
    let spendingOutputs: UTXOService.OutputCollection
    let destination: Payment.TransferDestination
    let token: MixinTokenItem
    let amount: Decimal
    let extra: TransferExtra
    let reference: String?
    
    private(set) var kernelTransactionHash: String?
    
    private init(
        session: SignedInSession,
        behavior: Behavior, traceID: String, spendingOutputs: UTXOService.OutputCollection,
        destination: Payment.TransferDestination, token: MixinTokenItem, amount: Decimal,
        extra: TransferExtra, reference: String?
    ) {
        self.session = session
        self.behavior = behavior
        self.traceID = traceID
        self.spendingOutputs = spendingOutputs
        self.destination = destination
        self.token = token
        self.amount = amount
        self.extra = extra
        self.reference = reference
    }
    
    static func transfer(
        session: SignedInSession,
        traceID: String, spendingOutputs: UTXOService.OutputCollection,
        destination: Payment.TransferDestination, token: MixinTokenItem,
        amount: Decimal, extra: TransferExtra, reference: String?
    ) -> TransferPaymentOperation {
        TransferPaymentOperation(
            session: session,
            behavior: .transfer,
            traceID: traceID,
            spendingOutputs: spendingOutputs,
            destination: destination,
            token: token,
            amount: amount,
            extra: extra,
            reference: reference
        )
    }
    
    static func inscription(
        session: SignedInSession,
        traceID: String, spendingOutputs: UTXOService.OutputCollection,
        destination: Payment.TransferDestination, token: MixinTokenItem,
        memo: String, reference: String?, context: Payment.InscriptionContext
    ) -> TransferPaymentOperation {
        TransferPaymentOperation(
            session: session,
            behavior: .inscription(context),
            traceID: traceID,
            spendingOutputs: spendingOutputs,
            destination: destination,
            token: token,
            amount: context.transferAmount,
            extra: .plain(memo),
            reference: reference
        )
    }
    
    static func consolidation(
        session: SignedInSession,
        traceID: String, outputs: UTXOService.OutputCollection,
        destination: Payment.TransferDestination, token: MixinTokenItem
    ) -> TransferPaymentOperation {
        TransferPaymentOperation(
            session: session,
            behavior: .consolidation,
            traceID: traceID,
            spendingOutputs: outputs,
            destination: destination,
            token: token,
            amount: outputs.amount,
            extra: .plain(""),
            reference: nil
        )
    }
    
    static func trade(
        session: SignedInSession,
        traceID: String,
        spendingOutputs: UTXOService.OutputCollection,
        destination: Payment.TransferDestination,
        token: MixinTokenItem,
        amount: Decimal,
        memo: String,
        reference: String?,
    ) -> TransferPaymentOperation {
        TransferPaymentOperation(
            session: session,
            behavior: .trade,
            traceID: traceID,
            spendingOutputs: spendingOutputs,
            destination: destination,
            token: token,
            amount: amount,
            extra: .plain(memo),
            reference: reference
        )
    }
    
    func start(pin: String) async throws {
        let kernelAssetID = token.kernelAssetID
        let senderID = session.client.userID
        let amount = TokenAmountFormatter.string(from: amount)
        session.client.logs.general.info(category: "Transfer", message: "Transfer: \(amount) \(token.symbol), to \(destination.debugDescription), traceID: \(traceID), behavior: \(behavior.description)")
        
        let tip = session.tip
        let spendKey = try await tip.spendPriv(pin: pin).hexEncodedString()
        session.client.logs.general.info(category: "Transfer", message: "SpendKey ready")
        
        let spendingOutputIDs = spendingOutputs.outputs.map(\.id)
        session.client.logs.general.info(category: "Transfer", message: "Spending \(spendingOutputs.debugDescription), id: \(spendingOutputIDs)")
        
        let inputsData = try spendingOutputs.encodeAsInputData()
        let outputKeys = try spendingOutputs.encodedKeys()
        
        let ghostKeyRequests: [GhostKeyRequest]
        switch destination {
        case let .user(opponent):
            ghostKeyRequests = GhostKeyRequest.contactTransfer(receiverIDs: [opponent.userId], senderIDs: [senderID], traceID: traceID)
        case let .multisig(_, receivers):
            ghostKeyRequests = GhostKeyRequest.contactTransfer(receiverIDs: receivers.map(\.userId), senderIDs: [senderID], traceID: traceID)
        case .mainnet:
            ghostKeyRequests = GhostKeyRequest.mainnetAddressTransfer(senderID: senderID, traceID: traceID)
        }
        let ghostKeys = try await session.client.http.ghostKeys(requests: ghostKeyRequests)
        
        let receiverGhostKey = ghostKeys.first!
        let receiverKeys = receiverGhostKey.keys.joined(separator: ",")
        let receiverMask = receiverGhostKey.mask
        
        let changeGhostKey = ghostKeys.last!
        let changeKeys = changeGhostKey.keys.joined(separator: ",")
        let changeMask = changeGhostKey.mask
        
        session.client.logs.general.info(category: "Transfer", message: "GhostKeys ready")
        
        var error: NSError?
        let tx: KernelTx?
        switch destination {
        case .user:
            guard let extra = extra.plainValue else {
                throw OperationError.transcodeExtra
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
                reference ?? "",
                &error
            )
        case let .multisig(threshold, _):
            guard let extra = extra.plainValue else {
                throw OperationError.transcodeExtra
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
                reference ?? "",
                &error
            )
        case let .mainnet(threshold, address):
            guard let extra = extra.hexEncodedValue else {
                throw OperationError.transcodeExtra
            }
            tx = KernelBuildTxToKernelAddress(
                kernelAssetID,
                amount,
                threshold,
                address,
                inputsData,
                changeKeys,
                changeMask,
                extra,
                reference ?? "",
                &error
            )
        }
        guard error == nil, let tx else {
            throw OperationError.buildTx(error)
        }
        self.kernelTransactionHash = tx.hash
        session.client.logs.general.info(category: "Transfer", message: "Tx built")
        
        let verifyRequest = TransactionRequest(id: traceID, raw: tx.raw)
        session.client.logs.general.info(category: "Transfer", message: "Will verify: \(verifyRequest.id)")
        let verifyResponses = try await session.client.http.requestTransaction(requests: [verifyRequest])
        guard let verifyResponse = verifyResponses.first(where: { $0.requestID == verifyRequest.id }) else {
            throw OperationError.invalidTransactionResponse
        }
        let viewKeys = verifyResponse.views.joined(separator: ",")
        let signedTx = KernelSignTx(tx.raw, outputKeys, viewKeys, spendKey, false, &error)
        guard let signedTx, error == nil else {
            throw OperationError.sign(error)
        }
        session.client.logs.general.info(category: "Transfer", message: "Tx signed")
        
        let now = Date().rfc3339String()
        let changeOutput: Output?
        if let change = signedTx.change {
            let output = Output(change: change,
                                asset: kernelAssetID,
                                mask: changeMask,
                                keys: changeGhostKey.keys,
                                lastOutput: spendingOutputs.lastOutput)
            session.client.logs.general.info(category: "Transfer", message: "Created change output: \(output.id), amount: \(change.amount)")
            changeOutput = output
        } else {
            changeOutput = nil
            session.client.logs.general.info(category: "Transfer", message: "No change")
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
        let rawTransaction = RawTransaction(requestID: traceID,
                                            rawTransaction: signedTx.raw,
                                            receiverID: rawTransactionReceiverID,
                                            state: .unspent,
                                            type: .transfer,
                                            createdAt: now)
        let snapshotInscriptionHash: String? = switch behavior {
        case .inscription(let context):
            context.item.inscriptionHash
        case .consolidation, .transfer, .trade:
            nil
        }
        let snapshot = SafeSnapshot(
            type: .snapshot,
            assetID: token.assetID,
            amount: "-" + amount,
            userID: senderID,
            opponentID: snapshotOpponentID,
            memo: extra.hexEncodedValue ?? "",
            transactionHash: signedTx.hash,
            createdAt: now,
            traceID: traceID,
            inscriptionHash: snapshotInscriptionHash,
            withdrawal: nil,
        )
        let trace: Trace?
        switch destination {
        case .user, .multisig:
            trace = Trace(traceId: traceID,
                          assetId: token.assetID,
                          amount: amount,
                          opponentId: snapshotOpponentID,
                          destination: nil,
                          tag: nil,
                          snapshotId: snapshot.snapshotID, createdAt: now)
        case .mainnet:
            trace = nil
        }
        var outputs = [changeOutput].compactMap { $0 }
        var snapshots = [snapshot]
        var recipientID: String?
        var inscriptionContent: String?
        switch destination {
        case .user(let opponent):
            switch behavior {
            case .consolidation:
                let output = Output.consolidation(
                    hash: signedTx.hash,
                    asset: kernelAssetID,
                    amount: amount,
                    mask: receiverMask,
                    keys: receiverGhostKey.keys,
                    createdAt: now,
                    lastOutput: spendingOutputs.lastOutput,
                )
                outputs.append(output)
                snapshots = []
            case .inscription(let context):
                switch context.operation {
                case .transfer:
                    if let data = try? JSONEncoder.default.encode(context.item) {
                        inscriptionContent = String(data: data, encoding: .utf8)
                    }
                case .release:
                    snapshots = []
                }
            case .transfer, .trade:
                break
            }
            if opponent.isCreatedByMessenger {
                recipientID = opponent.userId
            }
        case .multisig, .mainnet:
            break
        }
        let assetID = token.assetID
        try await session.client.signOutputs(with: spendingOutputIDs) { [session, outputs, snapshots, recipientID, inscriptionContent] db in
            for output in outputs {
                try output.save(db)
            }
            try trace?.save(db)
            try session.client.savePaymentSnapshots(snapshots, db: db)
            if let recipientID {
                try session.client.insertTransferMessages(
                    for: snapshots,
                    senderID: senderID,
                    recipientID: recipientID,
                    inscriptionContent: inscriptionContent,
                    createdAt: now,
                    db: db,
                ) { id in
                    session.managedTasks.submit(CreateConversationTask(conversationID: id))
                }
            }
            try rawTransaction.save(db)
            try session.utxoService.updateBalance(assetID: assetID, kernelAssetID: kernelAssetID, db: db)
        }
        let broadcastRequest = TransactionRequest(id: traceID, raw: signedTx.raw)
        _ = try await session.client.broadcast(requests: [broadcastRequest], checking: [traceID])
        await session.markBroadcastTransactionsSigned(requestIDs: [rawTransaction.requestID])
        NotificationCenter.default.post(onMainThread: dismissSearchNotification, object: nil)
        session.client.logs.general.info(category: "Transfer", message: "RawTx signed")
        
        switch behavior {
        case .transfer:
            session.client.userDefaults.user[.hasPerformedTransfer] = true
            session.client.userDefaults.wallet[.defaultTransferAssetID] = token.assetID
        case .consolidation, .inscription, .trade:
            break
        }
    }
    
}
