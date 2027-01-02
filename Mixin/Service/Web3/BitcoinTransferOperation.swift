import Foundation
import MixinFoundation
import WalletConnectSign
import MixinClient

class BitcoinTransferOperation: Web3TransferOperation {
    
    enum SigningError: Error {
        case feeNotReady
        case missingToAddress
    }
    
    enum InitError: Error {
        case missingToken
        case invalidOutputAmount(String)
        case insufficientOutputs
        case buildTransaction
    }
    
    static let assetID = AssetID.btc
    
    fileprivate let token: Web3TokenItem
    fileprivate let sendAmount: Decimal
    
    @MainActor
    fileprivate var spendingOutputs: [Web3Output]?
    
    private let markAddressUsed: Bool
    
    fileprivate init(
        signedInSession: SignedInSession,
        wallet: Web3Wallet,
        fromAddress: Web3Address,
        toAddress: String,
        simulationDisplay: SimulationDisplay,
        isFeeWaived: Bool,
        markAddressUsed: Bool,
        sendAmount: Decimal,
    ) async throws {
        let token = try await signedInSession.web3Store.tokens.token(
            walletID: wallet.walletID,
            assetID: Self.assetID
        )
        guard let token else {
            throw InitError.missingToken
        }
        self.token = token
        self.sendAmount = sendAmount
        self.markAddressUsed = markAddressUsed
        super.init(
            signedInSession: signedInSession,
            wallet: wallet,
            fromAddress: fromAddress,
            toAddress: toAddress,
            chain: .bitcoin,
            feeToken: token,
            simulationDisplay: simulationDisplay,
            isFeeWaived: isFeeWaived,
        )
    }
    
    override func start(pin: String) async throws {
        let (fee, spendingOutputs) = await MainActor.run {
            (self.fee?.selected, self.spendingOutputs)
        }
        guard let fee, let spendingOutputs else {
            throw SigningError.feeNotReady
        }
        guard let toAddress else {
            throw SigningError.missingToAddress
        }
        await MainActor.run {
            updateState(.signing)
        }
        let signedTransaction: Bitcoin.SignedTransaction
        do {
            signedInSession.client.logs.web3.info(category: "BTCTransfer", message: "Start")
            let privateKey = try await wallet.bitcoinPrivateKey(session: signedInSession, pin: pin, address: fromAddress)
            signedInSession.client.logs.web3.info(category: "BTCTransfer", message: "Spend outputs: \(spendingOutputs)")
            signedTransaction = try Bitcoin.signedTransaction(
                outputs: spendingOutputs,
                sendAddress: fromAddress.destination,
                sendAmount: sendAmount,
                fee: fee.amount,
                receiveAddress: toAddress,
                privateKey: privateKey
            )
            if let changeOutput = signedTransaction.changeOutput {
                signedInSession.client.logs.web3.info(category: "BTCTransfer", message: "Change: \(changeOutput)")
            }
        } catch {
            signedInSession.client.logs.web3.error(category: "BTCTransfer", message: "Failed to sign: \(error)")
            await MainActor.run {
                self.updateState(.signingFailed(error))
            }
            return
        }
        let feeRate = TokenAmountFormatter.string(
            from: fee.amount / .satoshi / Decimal(signedTransaction.vsize),
        )
        await MainActor.run {
            self.updateState(.sending)
        }
        do {
            signedInSession.client.logs.web3.info(category: "BTCTransfer", message: "Will send tx")
            let rawTransaction = try await signedInSession.route.web3
                .postTransaction(
                    chainID: ChainID.bitcoin,
                    from: fromAddress.destination,
                    rawTransaction: signedTransaction.transaction,
                    feeType: isFeeWaived ? .free : nil,
                )
                .replacingNonce(with: feeRate)
            let hash = rawTransaction.hash
            signedInSession.client.logs.web3.info(category: "BTCTransfer", message: "Tx sent, hash: \(hash)")
            if markAddressUsed {
                try? await signedInSession.client.userStore { store in
                    try await store.markAddressUsed(
                        chainID: chain.chainID,
                        destination: toAddress,
                        tag: "",
                        usedAt: Date(),
                    )
                }
            }
            let pendingTransaction = Web3Transaction(
                rawTransaction: rawTransaction,
                fee: fee,
                myAddress: fromAddress.destination,
            )
            let walletID = wallet.walletID
            let address = fromAddress.destination
            let assetID = token.assetID
            let previousChangeOutputID = (self as? BitcoinRBFOperation)?.previousChangeOutputID
            let spendingOutputIDs = spendingOutputs.map(\.id)
            let changeOutput = signedTransaction.changeOutput
            await signedInSession.web3Store.transactions.savePending(pendingTransaction) { db in
                try rawTransaction.save(db)
                if let id = previousChangeOutputID {
                    try Web3Store.Outputs.delete(id: id, in: db)
                }
                try Web3Store.Outputs.sign(
                    outputIDs: spendingOutputIDs,
                    save: changeOutput,
                    in: db,
                )
                try Web3Store.Tokens.updateAmountByOutputs(
                    walletID: walletID,
                    address: address,
                    assetID: assetID,
                    in: db,
                    postTokenChangeNotification: true,
                )
            }
            signedInSession.client.logs.web3.info(category: "BTCTransfer", message: "Tx saved")
            await MainActor.run {
                self.updateState(.success)
            }
        } catch {
            signedInSession.client.logs.web3.error(category: "BTCTransfer", message: "Failed to send: \(error)")
            await MainActor.run {
                self.updateState(.sendingFailed(error))
            }
        }
    }
    
    override func reject() {
        
    }
    
}

final class BitcoinTransferToAddressOperation: BitcoinTransferOperation {
    
    private let payment: Web3SendingTokenToAddressPayment
    private let allOutputs: [Web3Output]
    
    init(
        signedInSession: SignedInSession,
        payment: Web3SendingTokenToAddressPayment,
        decimalAmount: Decimal,
    ) async throws {
        let allOutputs = try await signedInSession.web3Store.outputs.outputs(
            address: payment.fromAddress.destination,
            assetID: payment.token.assetID,
            status: [.unspent, .pending],
        )
        let simulation: TransactionSimulation = .byLocal(
            token: payment.token,
            amount: -decimalAmount,
            from: payment.fromAddress.destination,
        )
        let isFeeWaived = payment.toAddressLabel?.isFeeWaived() ?? false
        self.payment = payment
        self.allOutputs = allOutputs
        try await super.init(
            signedInSession: signedInSession,
            wallet: payment.wallet,
            fromAddress: payment.fromAddress,
            toAddress: payment.toAddress,
            simulationDisplay: .byLocal(simulation),
            isFeeWaived: isFeeWaived,
            markAddressUsed: true,
            sendAmount: decimalAmount,
        )
    }
    
    override func reloadFee() async throws -> Fee {
        let fee: Fee
        let info = try await signedInSession.route.rpc.bitcoinNetworkInfo(feeRate: nil)
        do {
            let calculator = Bitcoin.P2WPKHFeeCalculator(
                outputs: allOutputs,
                rate: info.decimalFeeRate,
                minimum: info.minimalFee,
                rbfContext: nil,
            )
            let result = try calculator.calculate(transferAmount: sendAmount)
            fee = Fee.native(token: payment.token, amount: result.feeAmount)
            await MainActor.run {
                self.fee = fee
                self.spendingOutputs = result.spendingOutputs
                self.updateState(.ready)
            }
        } catch let .insufficientOutputs(feeAmount) {
            fee = Fee.native(token: payment.token, amount: feeAmount)
            await MainActor.run {
                self.fee = fee
                self.updateState(.unavailable(reason: R.string.localizable.insufficient_balance()))
            }
        }
        return fee
    }
    
}

// MARK: - Override Transactions
class BitcoinRBFOperation: BitcoinTransferOperation {
    
    enum InitError: Error {
        case invalidFeeRate(String)
        case missingSpentOutputs
        case invalidOutputsCount
        case missingTransferOutput
        case invalidCancellation
        case spentChangeOutput
        case notReplaceable
    }
    
    fileprivate let previousFeeAmount: Decimal
    fileprivate let previousFeeRate: String
    fileprivate let decimalPreviousFeeRate: Decimal
    fileprivate let previousSpentOutputs: [Web3Output]
    fileprivate let previousChangeOutputID: String?
    fileprivate let availableOutputs: [Web3Output]
    
    init(
        signedInSession: SignedInSession,
        wallet: Web3Wallet,
        fromAddress: Web3Address,
        rawTransaction: Web3RawTransaction,
        decodedTransaction: Bitcoin.DecodedTransaction,
        newToAddress: String,
        newSendAmount: Decimal,
        previousChangeOutputID: String?,
    ) async throws {
        guard decodedTransaction.isReplaceable else {
            throw InitError.notReplaceable
        }
        let previousFeeRate = rawTransaction.nonce
        let decimalPreviousFeeRate = Decimal(string: previousFeeRate, locale: .enUSPOSIX)
        guard let decimalPreviousFeeRate else {
            throw InitError.invalidFeeRate(previousFeeRate)
        }
        
        var availableOutputs = try await signedInSession.web3Store.outputs.outputs(
            address: fromAddress.destination,
            assetID: Self.assetID,
            status: [.unspent]
        )
        let spentOutputs = try await signedInSession.web3Store.outputs.outputs(
            ids: decodedTransaction.inputs.map(\.outputID)
        )
        guard spentOutputs.count == decodedTransaction.inputs.count else {
            throw InitError.missingSpentOutputs
        }
        availableOutputs.insert(contentsOf: spentOutputs, at: 0)
        
        let inputsAmount: Decimal = spentOutputs.reduce(0) { result, output in
            result + output.decimalAmount
        }
        let outputsAmount = Decimal(decodedTransaction.outputs.map(\.value).reduce(0, +)) * .satoshi
        let previousFeeAmount = inputsAmount - outputsAmount
        
        self.previousFeeAmount = previousFeeAmount
        self.previousFeeRate = previousFeeRate
        self.decimalPreviousFeeRate = decimalPreviousFeeRate
        self.previousSpentOutputs = spentOutputs
        self.previousChangeOutputID = previousChangeOutputID
        self.availableOutputs = availableOutputs
        try await super.init(
            signedInSession: signedInSession,
            wallet: wallet,
            fromAddress: fromAddress,
            toAddress: newToAddress,
            simulationDisplay: .hidden,
            isFeeWaived: false,
            markAddressUsed: false,
            sendAmount: newSendAmount,
        )
    }
    
}

final class BitcoinSpeedUpOperation: BitcoinRBFOperation {
    
    init(
        signedInSession: SignedInSession,
        wallet: Web3Wallet,
        fromAddress: Web3Address,
        transaction: Web3RawTransaction,
    ) async throws {
        let tx = try Bitcoin.decode(transaction: transaction.raw)
        guard tx.isReplaceable else {
            throw InitError.notReplaceable
        }
        guard tx.outputs.count == 1 || tx.outputs.count == 2 else {
            throw InitError.invalidOutputsCount
        }
        
        let transferOutput: Bitcoin.DecodedTransaction.Output
        let changeOutputID: String?
        let myAddress = fromAddress.destination
        if tx.outputs.count == 1 {
            transferOutput = tx.outputs[0]
            changeOutputID = nil
        } else if tx.outputs[0].address == myAddress && tx.outputs[1].address == myAddress {
            transferOutput = tx.outputs[0]
            changeOutputID = Web3Output.bitcoinOutputID(txid: transaction.hash, vout: 1)
        } else if tx.outputs[0].address == myAddress {
            transferOutput = tx.outputs[1]
            changeOutputID = Web3Output.bitcoinOutputID(txid: transaction.hash, vout: 0)
        } else if tx.outputs[1].address == myAddress {
            transferOutput = tx.outputs[0]
            changeOutputID = Web3Output.bitcoinOutputID(txid: transaction.hash, vout: 1)
        } else {
            throw InitError.missingTransferOutput
        }
        if let id = changeOutputID, !(try await signedInSession.web3Store.outputs.isOutputAvailable(id: id)) {
            throw InitError.spentChangeOutput
        }
        
        try await super.init(
            signedInSession: signedInSession,
            wallet: wallet,
            fromAddress: fromAddress,
            rawTransaction: transaction,
            decodedTransaction: tx,
            newToAddress: transferOutput.address,
            newSendAmount: Decimal(transferOutput.value) * .satoshi,
            previousChangeOutputID: changeOutputID,
        )
    }
    
    override func reloadFee() async throws -> Fee {
        let fee: Fee
        let info = try await signedInSession.route.rpc.bitcoinNetworkInfo(feeRate: previousFeeRate)
        do {
            if info.decimalFeeRate <= decimalPreviousFeeRate {
                let calculator = Bitcoin.P2WPKHFeeCalculator(
                    outputs: availableOutputs,
                    rate: decimalPreviousFeeRate,
                    minimum: info.minimalFee,
                    rbfContext: nil,
                )
                let result = try calculator.calculate(transferAmount: sendAmount)
                signedInSession.client.logs.web3.info(category: "BTCSpeedUp", message: "Already speedy")
                fee = Fee.native(token: token, amount: result.feeAmount)
                await MainActor.run {
                    self.fee = fee
                    self.updateState(.unavailable(reason: R.string.localizable.btc_tx_already_speedy()))
                }
            } else {
                let calculator = Bitcoin.P2WPKHFeeCalculator(
                    outputs: availableOutputs,
                    rate: info.decimalFeeRate,
                    minimum: max(info.minimalFee, previousFeeAmount),
                    rbfContext: .init(
                        originalFee: previousFeeAmount,
                        incrementalFee: info.incrementalFee,
                    ),
                )
                let result = try calculator.calculate(transferAmount: sendAmount)
                signedInSession.client.logs.web3.info(category: "BTCSpeedUp", message: "Using \(result)")
                fee = Fee.native(token: token, amount: result.feeAmount)
                await MainActor.run {
                    self.spendingOutputs = result.spendingOutputs
                    self.fee = fee
                    self.updateState(.ready)
                }
            }
        } catch let .insufficientOutputs(feeAmount) {
            fee = Fee.native(token: token, amount: feeAmount)
            await MainActor.run {
                self.fee = fee
                self.updateState(.unavailable(reason: R.string.localizable.insufficient_balance()))
            }
        }
        return fee
    }
    
}

final class BitcoinCancelOperation: BitcoinRBFOperation {
    
    private enum CancellationError: Error {
        case unexpectedChange
    }
    
    init(
        signedInSession: SignedInSession,
        wallet: Web3Wallet,
        fromAddress: Web3Address,
        transaction: Web3RawTransaction,
    ) async throws {
        let tx = try Bitcoin.decode(transaction: transaction.raw)
        guard tx.isReplaceable else {
            throw InitError.notReplaceable
        }
        guard tx.outputs.count == 1 || tx.outputs.count == 2 else {
            throw InitError.invalidOutputsCount
        }
        
        var changeOutputID: String?
        var hasOutputToOthers = false
        for (i, output) in tx.outputs.enumerated() {
            if output.address == fromAddress.destination {
                changeOutputID = Web3Output.bitcoinOutputID(txid: transaction.hash, vout: i)
            } else {
                hasOutputToOthers = true
            }
        }
        
        guard hasOutputToOthers else {
            throw InitError.invalidCancellation
        }
        if let id = changeOutputID, !(try await signedInSession.web3Store.outputs.isOutputAvailable(id: id)) {
            throw InitError.spentChangeOutput
        }
        
        try await super.init(
            signedInSession: signedInSession,
            wallet: wallet,
            fromAddress: fromAddress,
            rawTransaction: transaction,
            decodedTransaction: tx,
            newToAddress: fromAddress.destination,
            newSendAmount: -1,
            previousChangeOutputID: changeOutputID,
        )
    }
    
    override func reloadFee() async throws -> Fee {
        let fee: Fee
        let info = try await signedInSession.route.rpc.bitcoinNetworkInfo(feeRate: previousFeeRate)
        do {
            let calculator = Bitcoin.P2WPKHFeeCalculator(
                outputs: availableOutputs,
                rate: info.decimalFeeRate,
                minimum: info.minimalFee,
                rbfContext: .init(
                    originalFee: previousFeeAmount,
                    incrementalFee: info.incrementalFee,
                ),
            )
            let result = try calculator.calculateCancellation(
                requiredOutputIDs: Set(previousSpentOutputs.map(\.id)),
            )
            signedInSession.client.logs.web3.info(category: "BTCCancel", message: "Using \(result)")
            fee = Fee.native(token: token, amount: result.feeAmount)
            await MainActor.run {
                self.spendingOutputs = result.spendingOutputs
                self.fee = fee
                self.updateState(.ready)
            }
        } catch let .insufficientOutputs(feeAmount) {
            fee = Fee.native(token: token, amount: feeAmount)
            await MainActor.run {
                self.fee = fee
                self.updateState(.unavailable(reason: R.string.localizable.insufficient_balance()))
            }
        }
        return fee
    }
    
    override func start(pin: String) async throws {
        let (fee, spendingOutputs) = await MainActor.run {
            (self.fee?.selected, self.spendingOutputs)
        }
        guard let fee, let spendingOutputs else {
            throw SigningError.feeNotReady
        }
        await MainActor.run {
            updateState(.signing)
        }
        let totalInputsAmount = spendingOutputs.reduce(0) { (amount, output) in
            amount + output.decimalAmount
        }
        let sendAmount = totalInputsAmount - fee.amount
        let signedTransaction: Bitcoin.SignedTransaction
        do {
            signedInSession.client.logs.web3.info(category: "BTCCancel", message: "Start")
            let privateKey = try await wallet.bitcoinPrivateKey(session: signedInSession, pin: pin, address: fromAddress)
            signedInSession.client.logs.web3.info(category: "BTCCancel", message: "Cancel inputs: \(spendingOutputs)")
            signedTransaction = try Bitcoin.signedTransaction(
                outputs: spendingOutputs,
                sendAddress: fromAddress.destination,
                sendAmount: sendAmount,
                fee: fee.amount,
                receiveAddress: fromAddress.destination,
                privateKey: privateKey
            )
            guard signedTransaction.changeOutput == nil else {
                throw CancellationError.unexpectedChange
            }
        } catch {
            signedInSession.client.logs.web3.error(category: "BTCCancel", message: "Failed to sign: \(error)")
            await MainActor.run {
                self.updateState(.signingFailed(error))
            }
            return
        }
        let feeRate = TokenAmountFormatter.string(
            from: fee.amount / .satoshi / Decimal(signedTransaction.vsize),
        )
        await MainActor.run {
            self.updateState(.sending)
        }
        do {
            signedInSession.client.logs.web3.info(category: "BTCCancel", message: "Will send tx")
            let rawTransaction = try await signedInSession.route.web3
                .postTransaction(
                    chainID: ChainID.bitcoin,
                    from: fromAddress.destination,
                    rawTransaction: signedTransaction.transaction,
                    feeType: isFeeWaived ? .free : nil,
                )
                .replacingNonce(with: feeRate)
            signedInSession.client.logs.web3.info(category: "BTCCancel", message: "Tx sent, hash: \(rawTransaction.hash)")
            let pendingTransaction = Web3Transaction(
                rawTransaction: rawTransaction,
                fee: fee,
                myAddress: fromAddress.destination,
            )
            let now = Date().rfc3339String()
            let receivingOutput = Web3Output(
                id: Web3Output.bitcoinOutputID(txid: rawTransaction.hash, vout: 0),
                assetID: token.assetID,
                transactionHash: rawTransaction.hash,
                outputIndex: 0,
                amount: TokenAmountFormatter.string(from: sendAmount),
                address: fromAddress.destination,
                pubkeyHex: "",
                pubkeyType: "",
                status: .pending,
                createdAt: now,
                updatedAt: now,
            )
            let walletID = wallet.walletID
            let address = fromAddress.destination
            let assetID = token.assetID
            let previousChangeOutputID = self.previousChangeOutputID
            let spendingOutputIDs = spendingOutputs.map(\.id)
            await signedInSession.web3Store.transactions.savePending(pendingTransaction) { db in
                try rawTransaction.save(db)
                if let id = previousChangeOutputID {
                    try Web3Store.Outputs.delete(id: id, in: db)
                }
                try Web3Store.Outputs.sign(
                    outputIDs: spendingOutputIDs,
                    save: receivingOutput,
                    in: db,
                )
                try Web3Store.Tokens.updateAmountByOutputs(
                    walletID: walletID,
                    address: address,
                    assetID: assetID,
                    in: db,
                    postTokenChangeNotification: true,
                )
            }
            signedInSession.client.logs.web3.info(category: "BTCCancel", message: "Tx saved")
            await MainActor.run {
                self.updateState(.success)
            }
        } catch {
            signedInSession.client.logs.web3.error(category: "BTCCancel", message: "Failed to send: \(error)")
            await MainActor.run {
                self.updateState(.sendingFailed(error))
            }
        }
    }
    
}
