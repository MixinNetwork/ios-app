import Foundation
import MixinServices

final class TronTransferToAddressOperation: Web3TransferOperation {
    
    enum InitError: Error {
        case noFeeToken(String)
        case unsupportedToken
        case invalidAddress
        case invalidAmount(Decimal)
    }
    
    @MainActor
    private(set) var feeLimitSun: Int64?
    
    @MainActor
    override var isRetryPreparingAvailable: Bool {
        true
    }
    
    private let payment: Web3SendingTokenToAddressPayment
    private let decimalAmount: Decimal
    private let rawAmountDecimalString: String
    private let contractAddress: String?
    private let localSimulation: TransactionSimulation
    
    @MainActor
    private var preparedUnsignedTransaction: String?
    
    init(
        payment: Web3SendingTokenToAddressPayment,
        decimalAmount: Decimal,
        feeToken: Web3TokenItem?,
    ) throws {
        guard payment.chain == .tron else {
            throw InitError.unsupportedToken
        }
        guard TronAddress.isValid(payment.fromAddress.destination),
              TronAddress.isValid(payment.toAddress)
        else {
            throw InitError.invalidAddress
        }
        guard let plainAmount = TronAmountParser.plainString(from: decimalAmount) else {
            throw InitError.invalidAmount(decimalAmount)
        }
        let precision = Int(payment.token.precision)
        let rawAmountDecimalString: String
        let contractAddress: String?
        switch payment.token.tronTokenType {
        case .nativeTRX:
            guard let parsed = TronAmountParser.parseTRX(plainAmount, precision: precision),
                  !parsed.isZero
            else {
                throw InitError.invalidAmount(decimalAmount)
            }
            rawAmountDecimalString = parsed.rawBaseUnitsString
            contractAddress = nil
        case .trc20:
            guard let parsed = TronAmountParser.parseToken(plainAmount, precision: precision),
                  !parsed.isZero
            else {
                throw InitError.invalidAmount(decimalAmount)
            }
            rawAmountDecimalString = parsed.rawBaseUnitsString
            contractAddress = payment.token.assetKey
        case .trc10, .none:
            throw InitError.unsupportedToken
        }
        let resolvedFeeToken = if let feeToken {
            feeToken
        } else {
            try Self.resolveLocalFeeToken(
                walletID: payment.wallet.walletID,
                paymentToken: payment.token,
            )
        }
        let localSimulation: TransactionSimulation = .byLocal(
            token: payment.token,
            amount: -decimalAmount,
            from: payment.fromAddress.destination,
        )
        let isFeeWaived = payment.toAddressLabel?.isFeeWaived() ?? false
        self.payment = payment
        self.decimalAmount = decimalAmount
        self.rawAmountDecimalString = rawAmountDecimalString
        self.contractAddress = contractAddress
        self.localSimulation = localSimulation
        super.init(
            wallet: payment.wallet,
            fromAddress: payment.fromAddress,
            toAddress: payment.toAddress,
            chain: payment.chain,
            feeToken: resolvedFeeToken,
            simulationDisplay: .byRemoteWithLocalFallback(localSimulation),
            isFeeWaived: isFeeWaived,
        )
    }
    
    static func estimateFee(
        payment: Web3SendingTokenToAddressPayment,
        amount: Decimal,
    ) async throws -> (fee: Fee, feeLimitSun: Int64?) {
        guard payment.chain == .tron, payment.token.isTronTransferSupported else {
            throw InitError.unsupportedToken
        }
        guard TronAddress.isValid(payment.fromAddress.destination),
              TronAddress.isValid(payment.toAddress)
        else {
            throw InitError.invalidAddress
        }
        let feeToken = try await resolveFeeToken(
            walletID: payment.wallet.walletID,
            paymentToken: payment.token,
        )
        let response: RouteAPI.TronFee
        switch payment.token.tronTokenType {
        case .nativeTRX:
            response = try await RouteAPI.estimatedTronFee(
                from: payment.fromAddress.destination,
                to: payment.toAddress,
                data: nil,
            )
        case .trc20:
            let rawAmountString = trc20EstimateRawAmountString(
                decimalAmount: amount,
                precision: Int(payment.token.precision),
            )
            let data = try Tron.encodeTRC20TransferData(
                toAddress: payment.toAddress,
                rawAmountDecimalString: rawAmountString,
            )
            response = try await RouteAPI.estimatedTronFee(
                from: payment.fromAddress.destination,
                to: payment.token.assetKey,
                data: data,
            )
        case .trc10, .none:
            throw InitError.unsupportedToken
        }
        let fee = Fee.native(token: feeToken, amount: response.estimatedFeeTRX)
        return (fee: fee, feeLimitSun: response.feeLimitSun)
    }
    
    static func resolveFeeToken(
        walletID: String,
        paymentToken: Web3TokenItem,
    ) async throws -> Web3TokenItem {
        if let local = try? resolveLocalFeeToken(walletID: walletID, paymentToken: paymentToken) {
            return local
        }
        let tokens = try await Web3TransferOperation.tokens(
            walletID: walletID,
            assetIDs: [AssetID.trx],
        )
        guard let feeToken = tokens[AssetID.trx] else {
            throw InitError.noFeeToken(AssetID.trx)
        }
        return feeToken
    }
    
    @MainActor
    func load(fee: Fee, feeLimitSun: Int64?) {
        self.fee = fee
        self.feeLimitSun = feeLimitSun
    }
    
    override func reloadFee() async throws -> Fee {
        let estimated = try await Self.estimateFee(
            payment: payment,
            amount: decimalAmount,
        )
        await MainActor.run {
            self.fee = estimated.fee
            self.feeLimitSun = estimated.feeLimitSun
        }
        return estimated.fee
    }
    
    override func simulateTransaction() async throws -> TransactionSimulation {
        let unsignedTransaction: String
        do {
            guard await self.fee != nil else {
                throw SigningError.noFeeLoaded
            }
            let feeLimitSun = await self.feeLimitSun
            unsignedTransaction = try await buildAndVerifyUnsignedTransaction(
                feeLimitSun: feeLimitSun
            )
            await MainActor.run {
                self.preparedUnsignedTransaction = unsignedTransaction
            }
        } catch {
            Logger.web3.error(category: "TronTransfer", message: "Prepare unsigned tx failed: \(error)")
            await MainActor.run {
                self.updateState(.unavailable(reason: error.localizedDescription))
            }
            throw error
        }
        let simulation: TransactionSimulation
        do {
            let remote = try await RouteAPI.simulateTronTransaction(
                from: payment.fromAddress.destination,
                to: payment.toAddress,
                rawTransaction: unsignedTransaction,
            )
            if Self.hasSimulationChanges(remote) {
                simulation = remote
            } else {
                simulation = localSimulation
            }
        } catch {
            Logger.web3.warn(category: "TronTransfer", message: "Simulate tx failed, keeping local details: \(error)")
            simulation = localSimulation
        }
        await MainActor.run {
            self.updateState(.ready)
        }
        return simulation
    }
    
    override func start(pin: String) async throws {
        guard let fee = await self.fee?.selected else {
            throw SigningError.noFeeLoaded
        }
        let feeLimitSun = await self.feeLimitSun
        let cachedUnsigned = await self.preparedUnsignedTransaction
        await MainActor.run {
            self.updateState(.signing)
        }
        
        let signedTransaction: (signedJSON: String, txID: String)
        do {
            let privateKey = try await wallet.tronPrivateKey(pin: pin, address: fromAddress)
            let nowMilliseconds = currentTimestampMilliseconds()
            let unsignedTransaction: String
            if let cachedUnsigned,
               !Tron.isTransactionExpiringSoon(
                   transactionJSON: cachedUnsigned,
                   nowMilliseconds: nowMilliseconds,
                   bufferMilliseconds: Tron.defaultExpiryBufferMilliseconds,
               )
            {
                unsignedTransaction = cachedUnsigned
            } else {
                unsignedTransaction = try await buildAndVerifyUnsignedTransaction(
                    feeLimitSun: feeLimitSun
                )
                await MainActor.run {
                    self.preparedUnsignedTransaction = unsignedTransaction
                }
            }
            let review = try Tron.verifyMatchingTransfer(
                transactionJSON: unsignedTransaction,
                expectedOwnerAddress: fromAddress.destination,
                toAddress: payment.toAddress,
                rawAmountDecimalString: rawAmountDecimalString,
                contractAddress: contractAddress,
            )
            let signNowMilliseconds = currentTimestampMilliseconds()
            guard review.expirationMilliseconds > signNowMilliseconds else {
                throw Tron.Error.expiredTransaction
            }
            signedTransaction = try Tron.signTransaction(
                privateKey: privateKey,
                transactionJSON: unsignedTransaction,
            )
        } catch {
            Logger.web3.error(category: "TronTransfer", message: "Failed to sign: \(error)")
            await MainActor.run {
                self.updateState(.signingFailed(error))
            }
            throw error
        }
        
        await MainActor.run {
            self.updateState(.sending)
        }
        do {
            Logger.web3.info(category: "TronTransfer", message: "Will send tx: \(signedTransaction.txID)")
            let rawTransaction = try await RouteAPI.postTronTransaction(
                from: fromAddress.destination,
                to: payment.toAddress,
                rawTransaction: signedTransaction.signedJSON,
                feeType: isFeeWaived ? .free : nil,
            )
            let pendingSimulation: TransactionSimulation = if let remoteSimulation = rawTransaction.simulateTransaction,
                                                              Self.hasSimulationChanges(remoteSimulation)
            {
                remoteSimulation
            } else {
                localSimulation
            }
            let pendingTransaction = Web3Transaction(
                rawTransaction: rawTransaction,
                simulation: pendingSimulation,
                fee: fee,
                myAddress: fromAddress.destination,
            )
            Web3TransactionDAO.shared.save(transactions: [pendingTransaction]) { db in
                try rawTransaction.save(db)
            }
            payment.markAddressUsed()
            Logger.web3.info(category: "TronTransfer", message: "Txn sent, hash: \(rawTransaction.hash)")
            await MainActor.run {
                self.updateState(.success)
            }
        } catch {
            Logger.web3.error(category: "TronTransfer", message: "Failed to send: \(error)")
            await MainActor.run {
                self.updateState(.sendingFailed(error))
            }
            throw error
        }
    }
    
    override func reject() {
        
    }
    
    private func buildAndVerifyUnsignedTransaction(
        feeLimitSun: Int64?,
    ) async throws -> String {
        let blockReference = try await RouteAPI.tronLatestBlockReference()
        let timestampMilliseconds = currentTimestampMilliseconds()
        let expirationMilliseconds = blockReference.timestampMilliseconds + Tron.defaultExpirationDurationMilliseconds
        let unsignedTransaction: String
        if let contractAddress {
            let resolvedFeeLimit = feeLimitSun ?? Tron.defaultTRC20FeeLimitSun
            unsignedTransaction = try Tron.buildTRC20TransferTransaction(
                fromAddress: fromAddress.destination,
                contractAddress: contractAddress,
                toAddress: payment.toAddress,
                rawAmountDecimalString: rawAmountDecimalString,
                feeLimitSun: resolvedFeeLimit,
                blockReference: blockReference,
                timestampMilliseconds: timestampMilliseconds,
                expirationMilliseconds: expirationMilliseconds,
            )
        } else {
            guard let amountSun = Int64(rawAmountDecimalString), amountSun > 0 else {
                throw Tron.Error.invalidAmount
            }
            unsignedTransaction = try Tron.buildTransferTransaction(
                fromAddress: fromAddress.destination,
                toAddress: payment.toAddress,
                amountSun: amountSun,
                blockReference: blockReference,
                timestampMilliseconds: timestampMilliseconds,
                expirationMilliseconds: expirationMilliseconds,
            )
        }
        _ = try Tron.verifyMatchingTransfer(
            transactionJSON: unsignedTransaction,
            expectedOwnerAddress: fromAddress.destination,
            toAddress: payment.toAddress,
            rawAmountDecimalString: rawAmountDecimalString,
            contractAddress: contractAddress,
        )
        return unsignedTransaction
    }
    
    private func currentTimestampMilliseconds() -> Int64 {
        Int64(Date().timeIntervalSince1970 * Double(MSEC_PER_SEC))
    }
    
    private static func trc20EstimateRawAmountString(
        decimalAmount: Decimal,
        precision: Int,
    ) -> String {
        guard decimalAmount > 0,
              (0...TronAmountParser.maxTokenPrecision).contains(precision),
              let plainAmount = TronAmountParser.plainString(from: decimalAmount)
        else {
            return "1"
        }
        if let parsed = TronAmountParser.parseToken(plainAmount, precision: precision), !parsed.isZero {
            return parsed.rawBaseUnitsString
        }
        let roundingHandler = NSDecimalNumberHandler(
            roundingMode: .down,
            scale: Int16(min(precision, 38)),
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false,
        )
        let rounded = NSDecimalNumber(decimal: decimalAmount)
            .rounding(accordingToBehavior: roundingHandler)
            .decimalValue
        if rounded > 0,
           let roundedPlain = TronAmountParser.plainString(from: rounded),
           let parsed = TronAmountParser.parseToken(roundedPlain, precision: precision),
           !parsed.isZero
        {
            return parsed.rawBaseUnitsString
        }
        return "1"
    }
    
    private static func resolveLocalFeeToken(
        walletID: String,
        paymentToken: Web3TokenItem,
    ) throws -> Web3TokenItem {
        if paymentToken.assetID == AssetID.trx {
            return paymentToken
        }
        if let token = Web3TokenDAO.shared.token(walletID: walletID, assetID: AssetID.trx) {
            return token
        }
        if let otherWalletToken = Web3TokenDAO.shared.tokenItems(ids: [AssetID.trx]).first {
            return Web3TokenItem(
                token: Web3Token(
                    token: otherWalletToken,
                    replacingWalletID: walletID,
                    amount: "0",
                    usdPrice: otherWalletToken.usdPrice,
                ),
                hidden: false,
                chain: otherWalletToken.chain,
            )
        }
        if let mixinToken = TokenDAO.shared.tokenItem(assetID: AssetID.trx) {
            let web3Token = Web3Token(
                walletID: walletID,
                assetID: mixinToken.assetID,
                chainID: mixinToken.chainID,
                assetKey: mixinToken.assetKey,
                kernelAssetID: mixinToken.kernelAssetID,
                symbol: mixinToken.symbol,
                name: mixinToken.name,
                precision: mixinToken.precision,
                iconURL: mixinToken.iconURL,
                amount: "0",
                usdPrice: mixinToken.usdPrice,
                usdChange: mixinToken.usdChange,
                level: Web3Reputation.Level.verified.rawValue,
            )
            return Web3TokenItem(token: web3Token, hidden: false, chain: mixinToken.chain)
        }
        throw InitError.noFeeToken(AssetID.trx)
    }
    
    private static func hasSimulationChanges(_ simulation: TransactionSimulation) -> Bool {
        !(simulation.balanceChanges?.isEmpty ?? true) || !(simulation.approves?.isEmpty ?? true)
    }
    
}
