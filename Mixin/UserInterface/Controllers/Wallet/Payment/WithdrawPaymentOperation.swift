import Foundation
import GRDB
import MixinClient
import TIP
import MixinStorage

struct WithdrawPaymentOperation {
    
    enum Error: Swift.Error, LocalizedError {
        
        case buildWithdrawalTx(Swift.Error?)
        case buildFeeTx(Swift.Error?)
        case missingWithdrawalResponse
        case missingFeeResponse
        case alreadyPaid
        case signWithdrawal(Swift.Error?)
        case signFee(Swift.Error?)
        case insufficientFee
        case maxSpendingCountExceeded
        
        var errorDescription: String? {
            switch self {
            case .buildWithdrawalTx(let error):
                return error?.localizedDescription ?? "Null withdrawal tx"
            case .buildFeeTx(let error):
                return error?.localizedDescription ?? "Null fee tx"
            case .missingWithdrawalResponse:
                return "No withdrawal resp"
            case .missingFeeResponse:
                return "No fee resp"
            case .alreadyPaid:
                return "Already paid"
            case .signWithdrawal(let error):
                return error?.localizedDescription ?? "Sign withdrawal"
            case .signFee(let error):
                return error?.localizedDescription ?? "Sign fee"
            case .insufficientFee:
                return R.string.localizable.insufficient_transaction_fee()
            case .maxSpendingCountExceeded:
                return R.string.localizable.utxo_count_exceeded()
            }
        }
        
    }
    
    private enum Memo {
        static let empty = ""
        static let feeWaived = "mixin free fee"
    }
    
    let session: SignedInSession
    
    let traceID: String
    
    let withdrawalToken: MixinTokenItem
    let withdrawalTokenAmount: Decimal
    let withdrawalFiatMoneyAmount: Decimal
    
    let withdrawalOutputs: UTXOService.OutputCollection
    
    let feeToken: MixinToken
    let feeAmount: Decimal
    let isFeeTokenDifferent: Bool
    
    let address: WithdrawableAddress
    let addressLabel: AddressLabel?
    let addressID: String?
    
    private let cashierID = "674d6776-d600-4346-af46-58e77d8df185"
    
    init(
        session: SignedInSession,
        traceID: String, withdrawalToken: MixinTokenItem, withdrawalTokenAmount: Decimal,
        withdrawalFiatMoneyAmount: Decimal, withdrawalOutputs: UTXOService.OutputCollection,
        feeToken: MixinToken, feeAmount: Decimal, address: WithdrawableAddress,
        addressLabel: AddressLabel? = nil, addressID: String? = nil
    ) {
        self.session = session
        self.traceID = traceID
        self.withdrawalToken = withdrawalToken
        self.withdrawalTokenAmount = withdrawalTokenAmount
        self.withdrawalFiatMoneyAmount = withdrawalFiatMoneyAmount
        self.withdrawalOutputs = withdrawalOutputs
        self.feeToken = feeToken
        self.feeAmount = feeAmount
        self.isFeeTokenDifferent = withdrawalToken.assetID != feeToken.assetID
        self.address = address
        self.addressLabel = addressLabel
        self.addressID = addressID
    }
    
    func start(pin: String) async throws {
        let senderID = session.client.userID
        let threshold: Int32 = 1
        let fullAddress = address.fullRepresentation
        let withdrawalAmount = withdrawalTokenAmount
        let withdrawalAmountString = TokenAmountFormatter.string(from: withdrawalAmount)
        let feeAmountString = TokenAmountFormatter.string(from: feeAmount)
        let feeTraceID = UUID.uniqueObjectIDString(traceID, "FEE")
        session.client.logs.general.info(category: "Withdraw", message: "Withdraw: \(withdrawalAmount) \(withdrawalToken.symbol), fee: \(feeAmount) \(feeToken.symbol), to \(fullAddress), traceID: \(traceID), feeTraceID: \(feeTraceID)")
        
        let tip = session.tip
        let spendKey = try await tip.spendPriv(pin: pin).hexEncodedString()
        session.client.logs.general.info(category: "Withdraw", message: "SpendKey ready")
        
        let trace = Trace(traceId: traceID, assetId: withdrawalToken.assetID, amount: withdrawalAmountString, opponentId: nil, destination: address.destination, tag: address.tag, snapshotId: nil, createdAt: Date().rfc3339String())
        try await session.client.saveTrace(trace, removingBefore: Date().addingTimeInterval(-6 * .hour).rfc3339String())
        
        let feeOutputs: UTXOService.OutputCollection?
        if isFeeTokenDifferent {
            let result = try await session.utxoService.collectAvailableOutputs(
                kernelAssetID: feeToken.kernelAssetID,
                amount: feeAmount
            )
            switch result {
            case .insufficientBalance:
                throw Error.insufficientFee
            case .maxSpendingCountExceeded:
                throw Error.maxSpendingCountExceeded
            case .success(let collection):
                feeOutputs = collection
            }
        } else {
            feeOutputs = nil
        }
        session.client.logs.general.info(category: "Withdraw", message: "Withdraw \(withdrawalOutputs.debugDescription), id: \(withdrawalOutputs.outputs.map(\.id))")
        if let feeOutputs {
            session.client.logs.general.info(category: "Withdraw", message: "Fee \(feeOutputs.debugDescription), id: \(feeOutputs.outputs.map(\.id))")
        }
        
        let ghostKeyRequests: [GhostKeyRequest]
        if isFeeTokenDifferent {
            ghostKeyRequests = GhostKeyRequest.withdrawFee(receiverID: cashierID, senderID: senderID, traceID: traceID)
        } else {
            ghostKeyRequests = GhostKeyRequest.withdrawSubmit(receiverID: cashierID, senderID: senderID, traceID: traceID)
        }
        let ghostKeys = try await session.client.http.ghostKeys(requests: ghostKeyRequests)
        let feeOutputKeys = ghostKeys[0].keys.joined(separator: ",")
        let feeOutputMask = ghostKeys[0].mask
        let changeKeys = ghostKeys[1].keys.joined(separator: ",")
        let changeMask = ghostKeys[1].mask
        session.client.logs.general.info(category: "Withdraw", message: "GhostKeys ready")
        
        var error: NSError?
        
        let isFeeWaived = addressLabel?.isFeeWaived() ?? false
        let withdrawalTx = KernelBuildWithdrawalTx(
            withdrawalToken.kernelAssetID,
            withdrawalAmountString,
            address.destination,
            address.tag,
            isFeeTokenDifferent ? "" : feeAmountString,
            isFeeTokenDifferent ? "" : feeOutputKeys,
            isFeeTokenDifferent ? "" : feeOutputMask,
            try withdrawalOutputs.encodeAsInputData(),
            changeKeys,
            changeMask,
            (isFeeWaived && feeOutputs == nil) ? Memo.feeWaived : Memo.empty,
            &error
        )
        guard let withdrawalTx, error == nil else {
            throw Error.buildWithdrawalTx(error)
        }
        session.client.logs.general.info(category: "Withdraw", message: "Withdrawal tx built")
        
        var verifyRequests = [TransactionRequest(id: traceID, raw: withdrawalTx.raw)]
        let feeTx: String?
        if let feeOutputs {
            let feeChangeKeys = ghostKeys[2].keys.joined(separator: ",")
            let feeChangeMask = ghostKeys[2].mask
            let tx = KernelBuildTx(
                feeToken.kernelAssetID,
                feeAmountString,
                threshold,
                feeOutputKeys,
                feeOutputMask,
                try feeOutputs.encodeAsInputData(),
                feeChangeKeys,
                feeChangeMask,
                isFeeWaived ? Memo.feeWaived : Memo.empty,
                withdrawalTx.hash,
                &error
            )
            guard let tx, error == nil else {
                throw Error.buildFeeTx(error)
            }
            verifyRequests.append(TransactionRequest(id: feeTraceID, raw: tx.raw))
            feeTx = tx.raw
            session.client.logs.general.info(category: "Withdraw", message: "Fee tx built")
        } else {
            feeTx = nil
        }
        
        session.client.logs.general.info(category: "Withdraw", message: "Will verify: \(verifyRequests.map(\.id))")
        let verifyResponses = try await session.client.http.requestTransaction(requests: verifyRequests)
        guard let withdrawalVerifyResponse = verifyResponses.first(where: { $0.requestID == traceID }) else {
            throw Error.missingWithdrawalResponse
        }
        guard withdrawalVerifyResponse.state == Output.State.unspent.rawValue else {
            throw Error.alreadyPaid
        }
        let withdrawalViews = withdrawalVerifyResponse.views.joined(separator: ",")
        let signedWithdrawal = KernelSignTx(withdrawalTx.raw,
                                            try withdrawalOutputs.encodedKeys(),
                                            withdrawalViews,
                                            spendKey,
                                            isFeeTokenDifferent,
                                            &error)
        guard let signedWithdrawal, error == nil else {
            throw Error.signWithdrawal(error)
        }
        session.client.logs.general.info(category: "Withdraw", message: "Withdrawal signed")
        let now = Date().rfc3339String()
        let broadcastRequests: [TransactionRequest]
        let withdrawalSnapshotAmount = isFeeTokenDifferent ? withdrawalAmount : withdrawalAmount + feeAmount
        let withdrawalSnapshot = SafeSnapshot(
            type: .withdrawal,
            assetID: withdrawalToken.assetID,
            amount: "-" + TokenAmountFormatter.string(from: withdrawalSnapshotAmount),
            userID: senderID,
            opponentID: "",
            memo: Memo.empty,
            transactionHash: signedWithdrawal.hash,
            createdAt: now,
            traceID: traceID,
            inscriptionHash: nil,
            withdrawal: .init(hash: "", receiver: fullAddress)
        )
        if let feeOutputs, let feeTx {
            guard let feeResponse = verifyResponses.first(where: { $0.requestID == feeTraceID }) else {
                throw Error.missingFeeResponse
            }
            let feeViews = feeResponse.views.joined(separator: ",")
            let signedFee = KernelSignTx(feeTx,
                                         try feeOutputs.encodedKeys(),
                                         feeViews,
                                         spendKey,
                                         false,
                                         &error)
            guard let signedFee, error == nil else {
                throw Error.signFee(error)
            }
            session.client.logs.general.info(category: "Withdraw", message: "Fee signed")
            let feeSnapshot = SafeSnapshot(
                type: .snapshot,
                assetID: feeToken.assetID,
                amount: "-" + feeAmountString,
                userID: senderID,
                opponentID: cashierID,
                memo: Memo.empty,
                transactionHash: signedFee.hash,
                createdAt: now,
                traceID: feeTraceID, 
                inscriptionHash: nil,
                withdrawal: nil,
            )
            broadcastRequests = [
                TransactionRequest(id: traceID, raw: signedWithdrawal.raw),
                TransactionRequest(id: feeTraceID, raw: signedFee.raw)
            ]
            let spendingOutputIDs = withdrawalOutputs.outputs.map(\.id) + feeOutputs.outputs.map(\.id)
            let rawTransactions = [
                RawTransaction(requestID: traceID,
                               rawTransaction: signedWithdrawal.raw,
                               receiverID: fullAddress,
                               state: .unspent,
                               type: .withdrawal,
                               createdAt: now),
                RawTransaction(requestID: feeTraceID,
                               rawTransaction: signedFee.raw,
                               receiverID: fullAddress,
                               state: .unspent,
                               type: .fee,
                               createdAt: now),
            ]
            session.client.logs.general.info(category: "Withdraw", message: "Will sign: \(spendingOutputIDs)")
            var outputs: [Output] = []
            if let change = signedWithdrawal.change {
                let output = Output(change: change,
                                    asset: withdrawalToken.kernelAssetID,
                                    mask: ghostKeys[1].mask,
                                    keys: ghostKeys[1].keys,
                                    lastOutput: withdrawalOutputs.lastOutput)
                outputs.append(output)
                session.client.logs.general.info(category: "Withdraw", message: "Saved change output: \(output.amount)")
            } else {
                session.client.logs.general.info(category: "Withdraw", message: "No change")
            }
            if let change = signedFee.change {
                let output = Output(change: change,
                                    asset: feeToken.kernelAssetID,
                                    mask: ghostKeys[1].mask,
                                    keys: ghostKeys[2].keys,
                                    lastOutput: feeOutputs.lastOutput)
                outputs.append(output)
                session.client.logs.general.info(category: "Withdraw", message: "Saved fee change output: \(output.amount)")
            } else {
                session.client.logs.general.info(category: "Withdraw", message: "No fee change")
            }
            try await session.client.signOutputs(with: spendingOutputIDs) { [session, outputs, withdrawalToken, feeToken] db in
                for output in outputs {
                    try output.save(db)
                }
                try session.client.savePaymentSnapshots([withdrawalSnapshot, feeSnapshot], db: db)
                for transaction in rawTransactions {
                    try transaction.save(db)
                }
                try session.utxoService.updateBalance(
                    assetID: withdrawalToken.assetID,
                    kernelAssetID: withdrawalToken.kernelAssetID,
                    db: db,
                )
                try session.utxoService.updateBalance(
                    assetID: feeToken.assetID,
                    kernelAssetID: feeToken.kernelAssetID,
                    db: db,
                )
            }
        } else {
            broadcastRequests = [
                TransactionRequest(id: traceID, raw: signedWithdrawal.raw)
            ]
            let spendingOutputIDs = withdrawalOutputs.outputs.map(\.id)
            let rawTransaction = RawTransaction(requestID: traceID,
                                                rawTransaction: signedWithdrawal.raw,
                                                receiverID: fullAddress,
                                                state: .unspent,
                                                type: .withdrawal,
                                                createdAt: now)
            session.client.logs.general.info(category: "Withdraw", message: "Will sign: \(spendingOutputIDs)")
            var outputs: [Output] = []
            if let change = signedWithdrawal.change {
                let output = Output(change: change,
                                    asset: withdrawalToken.kernelAssetID,
                                    mask: ghostKeys[1].mask,
                                    keys: ghostKeys[1].keys,
                                    lastOutput: withdrawalOutputs.lastOutput)
                outputs.append(output)
                session.client.logs.general.info(category: "Withdraw", message: "Saved change output: \(output.id), amount: \(change.amount)")
            }
            try await session.client.signOutputs(with: spendingOutputIDs) { [session, outputs, withdrawalToken] db in
                for output in outputs {
                    try output.save(db)
                }
                try session.client.savePaymentSnapshots([withdrawalSnapshot], db: db)
                try rawTransaction.save(db)
                try session.utxoService.updateBalance(
                    assetID: withdrawalToken.assetID,
                    kernelAssetID: withdrawalToken.kernelAssetID,
                    db: db,
                )
            }
        }
        let broadcastRequestIDs = broadcastRequests.map(\.id)
        _ = try await session.client.broadcast(requests: broadcastRequests, checking: [traceID])
        await session.markBroadcastTransactionsSigned(requestIDs: broadcastRequestIDs)
        try? await session.client.userStore { store in
            try await store.markAddressUsed(
                chainID: withdrawalToken.chainID,
                destination: address.destination,
                tag: address.tag,
                usedAt: Date(),
            )
        }
        NotificationCenter.default.post(onMainThread: dismissSearchNotification, object: nil)
        session.client.logs.general.info(category: "Withdraw", message: "RawTx signed")
        if let addressID {
            session.client.userDefaults.wallet.modify(.withdrawnAddressIDs) { $0[addressID] = true }
        }
    }
    
}
