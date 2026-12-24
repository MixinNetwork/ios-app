import UIKit
import MixinClient
import MixinFoundation
import OrderedCollections

final class TradeWeb3SpotViewController: TradeSpotViewController {
    
    private let wallet: Web3Wallet
    private let slippage: Decimal = 0.01
    
    private var supportedChainIDs: Set<String>?
    
    override var sendTokenPrecision: Int {
        sendToken?.decimals ?? Int(MixinToken.internalPrecision)
    }
    
    private var walletID: String {
        wallet.walletID
    }
    
    init(
        session: SignedInSession,
        wallet: Web3Wallet,
        mode: TradeSpotViewController.Mode,
        supportedChainIDs: Set<String>?,
        sendAssetID: String?,
        sendAmount: Decimal?,
        receiveAssetID: String?,
        focusOnInput: Bool,
    ) {
        self.wallet = wallet
        self.supportedChainIDs = supportedChainIDs
        super.init(
            session: session,
            mode: mode,
            wallet: .common(wallet),
            sendAssetID: sendAssetID,
            sendAmount: sendAmount,
            receiveAssetID: receiveAssetID,
            focusOnInput: focusOnInput,
        )
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        var tags = ["wallet": "web3", "type": mode.rawValue]
        tags["source"] = UserOperationAnalytics.tradeSource?.rawValue
        EventReporting.report(event: .tradeSpotStart, tags: tags)
    }
    
    override func changeSendToken(_ sender: Any) {
        guard let supportedChainIDs else {
            return
        }
        let selector = TradeWeb3TokenSelectorViewController(
            session: session,
            wallet: wallet,
            supportedChainIDs: supportedChainIDs,
            intent: .send,
            selectedAssetID: sendToken?.assetID,
            defaultTokens: Array(swappableTokens.values),
            stockTokens: stockTokens,
        )
        selector.onSelected = { token in
            if token.assetID == self.receiveToken?.assetID {
                self.swapSendingReceiving()
            } else {
                self.setSendToken(token)
            }
        }
        present(selector, animated: true)
    }
    
    override func depositSendToken(_ sender: Any) {
        guard let sendToken else {
            return
        }
        let dataSource = Web3DepositDataSource(
            session: session,
            wallet: wallet,
            assetID: sendToken.assetID,
            symbol: sendToken.symbol
        )
        let deposit = DepositViewController(
            dataSource: dataSource,
            switchingBetweenNetworks: true
        )
        navigationController?.pushViewController(deposit, animated: true)
    }
    
    override func changeReceiveToken(_ sender: Any) {
        guard let supportedChainIDs else {
            return
        }
        let selector = TradeWeb3TokenSelectorViewController(
            session: session,
            wallet: wallet,
            supportedChainIDs: supportedChainIDs,
            intent: .receive,
            selectedAssetID: receiveToken?.assetID,
            defaultTokens: Array(swappableTokens.values),
            stockTokens: stockTokens,
        )
        selector.onSelected = { token in
            if token.assetID == self.sendToken?.assetID {
                self.swapSendingReceiving()
            } else {
                self.setReceiveToken(token)
            }
        }
        present(selector, animated: true)
    }
    
    override func review(_ sender: RoundedButton) {
        view.endEditing(false)
        Task {
            do {
                switch mode {
                case .simple:
                    try await reviewSimpleOrder()
                case .advanced:
                    try await reviewAdvancedOrder()
                }
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
                reviewButton.isBusy = false
            }
        }
    }
    
    override func balancedSwapToken(assetID: String) async throws -> BalancedSwapToken? {
        if let supportedChainIDs,
           let item = try await session.web3Store.tokens.token(walletID: walletID, assetID: assetID),
           supportedChainIDs.contains(item.chainID), // This could be redundant, no token with unsupported chain should exists in db
           let token = BalancedSwapToken(tokenItem: item)
        {
            return token
        } else {
            return nil
        }
    }
    
    override func balancedSwapTokens(
        from swappableTokens: [SwapToken]
    ) async throws -> OrderedDictionary<String, BalancedSwapToken> {
        if supportedChainIDs == nil {
            supportedChainIDs = try await session.web3Store.addresses.chainIDs(walletID: walletID)
        }
        let ids = swappableTokens.map(\.assetID)
        let availableTokens = try await session.web3Store.tokens.tokens(walletID: walletID, ids: ids)
            .reduce(into: [:]) { result, item in
                result[item.assetID] = item
            }
        let prices = try await session.client.currentPrices(assetIDs: ids)
        return swappableTokens.reduce(into: OrderedDictionary()) { result, token in
            guard let chainID = token.chain.chainID, supportedChainIDs?.contains(chainID) == true else {
                return
            }
            let marketPrice: Decimal? = if let value = prices[token.assetID] {
                Decimal(string: value, locale: .enUSPOSIX)
            } else {
                nil
            }
            if let item = availableTokens[token.assetID] {
                result[token.assetID] = BalancedSwapToken(
                    token: token,
                    balance: item.decimalBalance,
                    usdPrice: marketPrice ?? item.decimalUSDPrice,
                    isMalicious: item.isMalicious,
                )
            } else {
                result[token.assetID] = BalancedSwapToken(
                    token: token,
                    balance: 0,
                    usdPrice: 0,
                    isMalicious: false,
                )
            }
        }
    }
    
    override func inputSendAmount(multiplier: Decimal) {
        guard let sendToken else {
            return
        }
        var amount = sendToken.decimalBalance * multiplier
        amount = withUnsafePointer(to: amount) { amount in
            var rounded: Decimal = 0
            NSDecimalRound(&rounded, amount, sendToken.decimals, .down)
            return rounded
        }
        if amount >= MixinToken.minimalAmount {
            pricingModel.sendAmount = amount
            amountInputCell?.updateSendAmountTextField(amount: amount)
            startQuoteRequesterIfAvailable()
            reloadSections()
        }
    }
    
    private func reviewSimpleOrder() async throws {
        guard
            let quote,
            let sendToken = try await session.web3Store.tokens.token(walletID: walletID, assetID: quote.sendToken.assetID),
            let sendChain = Web3Chain.chain(chainID: sendToken.chainID),
            let sendingAddress = try await session.web3Store.addresses.address(walletID: walletID, chainID: sendToken.chainID),
            let receiveToken,
            let receiveChainID = receiveToken.chain.chainID,
            let receiveAddress = try await session.web3Store.addresses.address(walletID: walletID, chainID: receiveChainID)
        else {
            return
        }
        session.managedTasks.submit(AddBotIfNotFriendTask(userID: BotUserID.mixinRoute))
        let payment = Web3SendingTokenPayment(
            wallet: wallet,
            chain: sendChain,
            token: sendToken,
            fromAddress: sendingAddress
        )
        let request = SwapRequest(
            payer: session.client.userID,
            walletId: wallet.walletID,
            sendToken: quote.sendToken,
            sendAmount: quote.sendAmount,
            receiveToken: quote.receiveToken,
            source: .web3,
            slippage: slippage,
            payload: quote.payload,
            withdrawalDestination: receiveAddress.destination,
            referral: nil
        )
        reviewButton.isBusy = true
        do {
            let response = try await session.route.spot.swap(request: request)
            guard
                let depositDestination = response.depositDestination,
                quote.sendToken.assetID == response.quote.inputMint,
                quote.receiveToken.assetID == response.quote.outputMint,
                let sendAmount = Decimal(string: response.quote.inAmount, locale: .enUSPOSIX),
                let receiveAmount = Decimal(string: response.quote.outAmount, locale: .enUSPOSIX)
            else {
                showAutoHiddenHud(style: .error, text: R.string.localizable.invalid_payment_link())
                reviewButton.isBusy = false
                return
            }
            let addressPayment = Web3SendingTokenToAddressPayment(
                payment: payment,
                toAddress: depositDestination,
                toAddressLabel: nil
            )
            await presentPreview(
                mode: .simple,
                displayReceiverUserID: response.displayUserId,
                payment: addressPayment,
                sendAmount: sendAmount,
                receiveToken: receiveToken,
                receiveAmount: receiveAmount
            )
        } catch {
            showAutoHiddenHud(style: .error, text: error.localizedDescription)
            reviewButton.isBusy = false
        }
        EventReporting.report(event: .tradeSpotPreview)
    }
    
    private func reviewAdvancedOrder() async throws {
        guard
            let sendAssetID = sendToken?.assetID,
            let sendToken = try await session.web3Store.tokens.token(walletID: walletID, assetID: sendAssetID),
            let sendChain: Web3Chain = .chain(chainID: sendToken.chainID),
            let sendAmount = pricingModel.sendAmount,
            let sendTokenAddress = try await session.web3Store.addresses.address(walletID: walletID, chainID: sendToken.chainID),
            let receiveToken,
            let receiveChainID = receiveToken.chain.chainID,
            let receiveAmount = pricingModel.receiveAmount,
            let receiveTokenAddress = try await session.web3Store.addresses.address(walletID: walletID, chainID: receiveChainID)
        else {
            return
        }
        session.managedTasks.submit(AddBotIfNotFriendTask(userID: BotUserID.mixinRoute))
        reviewButton.isBusy = true
        let payment = Web3SendingTokenPayment(
            wallet: wallet,
            chain: sendChain,
            token: sendToken,
            fromAddress: sendTokenAddress
        )
        let request = Web3LimitOrderRequest(
            walletID: walletID,
            sendToken: sendToken,
            amount: sendAmount,
            assetDestination: sendTokenAddress.destination,
            receiveAssetID: receiveToken.assetID,
            expectedReceiveAmount: receiveAmount,
            receiveAssetDestination: receiveTokenAddress.destination,
            expireAt: selectedExpiry.date
        )
        do {
            let response = try await session.route.spot.createLimitOrder(request: request)
            let addressPayment = Web3SendingTokenToAddressPayment(
                payment: payment,
                toAddress: response.depositDestination,
                toAddressLabel: nil
            )
            await presentPreview(
                mode: .advanced(selectedExpiry),
                displayReceiverUserID: response.displayUserID,
                payment: addressPayment,
                sendAmount: sendAmount,
                receiveToken: receiveToken,
                receiveAmount: receiveAmount
            )
        } catch {
            showAutoHiddenHud(style: .error, text: error.localizedDescription)
            reviewButton.isBusy = false
        }
        EventReporting.report(event: .tradeSpotPreview)
    }
    
    private func presentPreview(
        mode: Payment.TradeContext.Mode,
        displayReceiverUserID: String,
        payment: Web3SendingTokenToAddressPayment,
        sendAmount: Decimal,
        receiveToken: BalancedSwapToken,
        receiveAmount: Decimal,
    ) async {
        do {
            let displayReceiver = try await session.client.localOrRemoteUser(id: displayReceiverUserID)
            let operation = switch payment.chain.specification {
            case .bitcoin:
                try await BitcoinTransferToAddressOperation(
                    signedInSession: session,
                    payment: payment,
                    decimalAmount: sendAmount,
                )
            case .pearl:
                try await PearlTransferToAddressOperation(
                    signedInSession: session,
                    payment: payment,
                    decimalAmount: sendAmount,
                )
            case .evm(let id):
                try await EVMTransferToAddressOperation(
                    signedInSession: session,
                    evmChainID: id,
                    payment: payment,
                    decimalAmount: sendAmount,
                    feePolicy: .prefersGaslessTrade,
                )
            case .solana:
                try await SolanaTransferToAddressOperation(
                    signedInSession: session,
                    payment: payment,
                    decimalAmount: sendAmount,
                    feePolicy: .prefersGaslessTrade,
                )
            }
            
            let fee = try await operation.reloadFee().selected
            let sendRequirement = BalanceRequirement(token: payment.token, amount: sendAmount)
            let feeRequirement = BalanceRequirement(token: fee.token, amount: fee.amount)
            let requirements = sendRequirement.merging(with: feeRequirement)
            let isBalanceSufficient = requirements.allSatisfy(\.isSufficient)
            
            let solanaRentExemptionFailure: Solana.RentExemptionFailedReason?
            if let operation = operation as? SolanaTransferToAddressOperation,
               let receiverAccountExists = operation.receiverAccountExists
            {
                solanaRentExemptionFailure = if payment.sendingNativeToken {
                    Solana.checkRentExemptionForSOLTransfer(
                        senderSOLBalance: payment.token.decimalBalance,
                        sendAmount: sendAmount,
                        fee: fee,
                        receiverAccountExists: receiverAccountExists
                    )
                } else {
                    Solana.checkRentExemptionForSPLTokenTransfer(
                        senderSOLBalance: fee.token.decimalBalance,
                        fee: fee,
                        receiverAccountExists: receiverAccountExists
                    )
                }
            } else {
                solanaRentExemptionFailure = nil
            }
            
            await MainActor.run {
                guard let homeContainer = UIApplication.shared.homeContainerViewController else {
                    return
                }
                guard isBalanceSufficient else {
                    reviewButton.isBusy = false
                    let insufficient = InsufficientBalanceViewController(
                        session: session,
                        intent: .commonWalletTransfer(
                            wallet: wallet,
                            transferring: sendRequirement,
                            fee: feeRequirement,
                        ),
                        receiver: .address(payment.toAddress, label: .contact(displayReceiver)),
                    )
                    homeContainer.present(insufficient, animated: true)
                    return
                }
                if let reason = solanaRentExemptionFailure {
                    reviewButton.isBusy = false
                    let insufficient = InsufficientBalanceViewController(
                        session: session,
                        intent: .commonWalletTrade(
                            wallet: wallet,
                            sol: operation.nativeFeeToken,
                            reason: reason,
                        ),
                        receiver: .address(payment.toAddress, label: .contact(displayReceiver)),
                    )
                    homeContainer.present(insufficient, animated: true)
                    return
                }
                let preview = TradeSpotPreviewViewController(
                    session: session,
                    wallet: .common(wallet),
                    mode: mode,
                    operation: .web3(operation),
                    sendToken: payment.token,
                    sendAmount: sendAmount,
                    receiveToken: receiveToken,
                    receiveAmount: receiveAmount,
                    receiver: displayReceiver,
                    warnings: []
                )
                preview.onDismiss = { [weak self] in
                    self?.reviewButton.isBusy = false
                }
                homeContainer.present(preview, animated: true)
            }
        } catch {
            await MainActor.run {
                showAutoHiddenHud(style: .error, text: "\(error)")
                self.reviewButton.isBusy = false
            }
        }
    }
    
}

extension TradeWeb3SpotViewController: PendingTradeOrderLoader.Delegate {
    
    func pendingSwapOrder(_ loader: PendingTradeOrderLoader, didLoad orders: [TradeOrder]) async throws {
        switch mode {
        case .simple:
            break
        case .advanced:
            let tokens = try await TradeOrderTokenLoader(session: session).tradeOrderTokens(orders: orders)
            let viewModels = orders.map { order in
                TradeOrderViewModel(
                    order: order,
                    wallet: .common(wallet),
                    payToken: tokens[order.payAssetID],
                    receiveToken: tokens[order.receiveAssetID]
                )
            }.sorted { one, another in
                one.createdAt > another.createdAt
            }
            try Task.checkCancellation()
            reload(openOrders: viewModels)
        }
    }
    
}
