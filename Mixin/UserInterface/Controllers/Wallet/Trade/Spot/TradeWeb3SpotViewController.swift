import UIKit
import OrderedCollections
import MixinServices

final class TradeWeb3SpotViewController: TradeSpotViewController {
    
    private let wallet: Web3Wallet
    private let supportedChainIDs: Set<String>
    private let slippage: Decimal = 0.01
    
    override var sendTokenPrecision: Int {
        sendToken?.decimals ?? Int(MixinToken.internalPrecision)
    }
    
    private var walletID: String {
        wallet.walletID
    }
    
    init(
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
            ?? Web3AddressDAO.shared.chainIDs(walletID: wallet.walletID)
        super.init(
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
        reporter.report(event: .tradeSpotStart, tags: tags)
    }
    
    override func changeSendToken(_ sender: Any) {
        let selector = TradeWeb3TokenSelectorViewController(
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
        let selector = TradeWeb3TokenSelectorViewController(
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
        switch mode {
        case .simple:
            reviewSimpleOrder()
        case .advanced:
            reviewAdvancedOrder()
        }
    }
    
    override func balancedSwapToken(assetID: String) -> BalancedSwapToken? {
        if let item = Web3TokenDAO.shared.token(walletID: walletID, assetID: assetID),
           supportedChainIDs.contains(item.chainID), // This could be redundant, no token with unsupported chain should exists in db
           item.isTronTransferSupported,
           let token = BalancedSwapToken(tokenItem: item)
        {
            return token
        } else {
            return nil
        }
    }
    
    override func balancedSwapTokens(
        from swappableTokens: [SwapToken]
    ) -> OrderedDictionary<String, BalancedSwapToken> {
        let ids = swappableTokens.map(\.assetID)
        let availableTokens = Web3TokenDAO.shared.tokens(walletID: walletID, ids: ids)
            .reduce(into: [:]) { result, item in
                result[item.assetID] = item
            }
        let prices = MarketDAO.shared.currentPrices(assetIDs: ids)
        return swappableTokens.reduce(into: OrderedDictionary()) { result, token in
            guard let chainID = token.chain.chainID, supportedChainIDs.contains(chainID) else {
                return
            }
            if chainID == ChainID.tron {
                if let item = availableTokens[token.assetID] {
                    switch TronTokenType.resolve(
                        assetID: item.assetID,
                        chainID: item.chainID,
                        assetKey: item.assetKey,
                    ) {
                    case .nativeTRX, .trc20:
                        break
                    case .trc10, .none:
                        return
                    }
                } else if token.assetID != AssetID.trx,
                          !token.address.isEmpty,
                          !TronAddress.isValid(token.address)
                {
                    return
                }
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
    
    private func fetchUser(userID: String, sender: RoundedButton) async -> UserItem? {
        var receiveUser = UserDAO.shared.getUser(userId: userID)
        if receiveUser == nil {
            switch UserAPI.showUser(userId: userID) {
            case let .success(user):
                UserDAO.shared.updateUsers(users: [user])
                receiveUser = UserItem.createUser(from: user)
            case let .failure(error):
                await MainActor.run {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                    sender.isBusy = false
                }
            }
        }
        return receiveUser
    }
    
    private func reviewSimpleOrder() {
        guard
            let quote,
            let sendToken = Web3TokenDAO.shared.token(walletID: walletID, assetID: quote.sendToken.assetID),
            supportedChainIDs.contains(sendToken.chainID),
            sendToken.isTronTransferSupported,
            let sendChain = Web3Chain.chain(chainID: sendToken.chainID),
            let sendingAddress = Web3AddressDAO.shared.address(walletID: walletID, chainID: sendToken.chainID),
            let receiveToken,
            let receiveChainID = receiveToken.chain.chainID,
            supportedChainIDs.contains(receiveChainID),
            let receiveAddress = Web3AddressDAO.shared.address(walletID: walletID, chainID: receiveChainID)
        else {
            return
        }
        let job = AddBotIfNotFriendJob(userID: BotUserID.mixinRoute)
        ConcurrentJobQueue.shared.addJob(job: job)
        let payment = Web3SendingTokenPayment(
            wallet: wallet,
            chain: sendChain,
            token: sendToken,
            fromAddress: sendingAddress
        )
        let request = SwapRequest(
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
        RouteAPI.swap(request: request) { [weak self] response in
            guard let self else {
                return
            }
            switch response {
            case .success(let response):
                guard
                    let depositDestination = response.depositDestination,
                    quote.sendToken.assetID == response.quote.inputMint,
                    quote.receiveToken.assetID == response.quote.outputMint,
                    let sendAmount = Decimal(string: response.quote.inAmount, locale: .enUSPOSIX),
                    let receiveAmount = Decimal(string: response.quote.outAmount, locale: .enUSPOSIX)
                else {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.invalid_payment_link())
                    self.reviewButton.isBusy = false
                    return
                }
                let addressPayment = Web3SendingTokenToAddressPayment(
                    payment: payment,
                    toAddress: depositDestination,
                    toAddressLabel: nil
                )
                Task {
                    await self.presentPreview(
                        mode: .simple,
                        displayReceiverUserID: response.displayUserId,
                        payment: addressPayment,
                        sendAmount: sendAmount,
                        receiveToken: receiveToken,
                        receiveAmount: receiveAmount
                    )
                }
            case .failure(let error):
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
                reviewButton.isBusy = false
            }
        }
        reporter.report(event: .tradeSpotPreview)
    }
    
    private func reviewAdvancedOrder() {
        guard
            let sendAssetID = sendToken?.assetID,
            let sendToken = Web3TokenDAO.shared.token(walletID: walletID, assetID: sendAssetID),
            supportedChainIDs.contains(sendToken.chainID),
            sendToken.isTronTransferSupported,
            let sendChain: Web3Chain = .chain(chainID: sendToken.chainID),
            let sendAmount = pricingModel.sendAmount,
            let sendTokenAddress = Web3AddressDAO.shared.address(walletID: walletID, chainID: sendToken.chainID),
            let receiveToken,
            let receiveChainID = receiveToken.chain.chainID,
            supportedChainIDs.contains(receiveChainID),
            let receiveAmount = pricingModel.receiveAmount,
            let receiveTokenAddress = Web3AddressDAO.shared.address(walletID: walletID, chainID: receiveChainID)
        else {
            return
        }
        let job = AddBotIfNotFriendJob(userID: BotUserID.mixinRoute)
        ConcurrentJobQueue.shared.addJob(job: job)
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
        RouteAPI.createLimitOrder(request: request) { [selectedExpiry, weak self] result in
            switch result {
            case let .success(response):
                let addressPayment = Web3SendingTokenToAddressPayment(
                    payment: payment,
                    toAddress: response.depositDestination,
                    toAddressLabel: nil
                )
                Task {
                    await self?.presentPreview(
                        mode: .advanced(selectedExpiry),
                        displayReceiverUserID: response.displayUserID,
                        payment: addressPayment,
                        sendAmount: sendAmount,
                        receiveToken: receiveToken,
                        receiveAmount: receiveAmount
                    )
                }
            case let .failure(error):
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
                self?.reviewButton.isBusy = false
            }
        }
        reporter.report(event: .tradeSpotPreview)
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
            let displayReceiver: UserItem
            if let user = UserDAO.shared.getUser(userId: displayReceiverUserID) {
                displayReceiver = user
            } else {
                let response = try await UserAPI.user(userID: displayReceiverUserID)
                UserDAO.shared.updateUsers(users: [response])
                displayReceiver = UserItem.createUser(from: response)
            }
            
            let operation: Web3TransferOperation
            switch payment.chain.specification {
            case .bitcoin:
                operation = try BitcoinTransferToAddressOperation(
                    payment: payment,
                    decimalAmount: sendAmount
                )
            case .pearl:
                operation = try PearlTransferToAddressOperation(
                    payment: payment,
                    decimalAmount: sendAmount
                )
            case .evm(let id):
                operation = try EVMTransferToAddressOperation(
                    evmChainID: id,
                    payment: payment,
                    decimalAmount: sendAmount,
                    feePolicy: .prefersGaslessTrade,
                )
            case .solana:
                operation = try SolanaTransferToAddressOperation(
                    payment: payment,
                    decimalAmount: sendAmount,
                    feePolicy: .prefersGaslessTrade,
                )
            case .tron:
                let feeToken = try await TronTransferToAddressOperation.resolveFeeToken(
                    walletID: walletID,
                    paymentToken: payment.token,
                )
                operation = try TronTransferToAddressOperation(
                    payment: payment,
                    decimalAmount: sendAmount,
                    feeToken: feeToken,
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
    
    func pendingSwapOrder(_ loader: PendingTradeOrderLoader, didLoad orders: [TradeOrder]) {
        switch mode {
        case .simple:
            break
        case .advanced:
            let tokens = Web3OrderDAO.shared.tradeOrderTokens(orders: orders)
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
            DispatchQueue.main.async {
                self.reload(openOrders: viewModels)
            }
        }
    }
    
}
