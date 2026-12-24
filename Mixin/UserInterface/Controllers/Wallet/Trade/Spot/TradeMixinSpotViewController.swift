import UIKit
import MixinClient
import MixinFoundation
import OrderedCollections

final class TradeMixinSpotViewController: TradeSpotViewController {
    
    override var sendTokenPrecision: Int {
        Int(MixinToken.internalPrecision)
    }
    
    private let referral: String?
    
    
    init(
        session: SignedInSession,
        mode: Mode,
        sendAssetID: String?,
        sendAmount: Decimal?,
        receiveAssetID: String?,
        referral: String?,
        focusOnInput: Bool,
    ) {
        self.referral = referral
        super.init(
            session: session,
            mode: mode,
            wallet: .privacy,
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
        var tags = ["wallet": "main", "type": mode.rawValue]
        tags["source"] = UserOperationAnalytics.tradeSource?.rawValue
        EventReporting.report(event: .tradeSpotStart, tags: tags)
        
        if mode == .simple {
            showMarketRecommendations()
        }
    }
    
    override func changeSendToken(_ sender: Any) {
        let selector = TradeMixinTokenSelectorViewController(
            session: session,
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
        let dataSource = MixinDepositDataSource(
            session: session,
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
        let selector = TradeMixinTokenSelectorViewController(
            session: session,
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
        session.managedTasks.submit(AddBotIfNotFriendTask(userID: BotUserID.mixinRoute))
        switch mode {
        case .simple:
            reviewSimpleOrder(reviewButton: sender)
        case .advanced:
            reviewAdvancedOrder(reviewButton: sender)
        }
    }
    
    override func balancedSwapToken(assetID: String) async throws -> BalancedSwapToken? {
        if let item = try await session.client.tokenItem(assetID: assetID), let token = BalancedSwapToken(tokenItem: item) {
            return token
        } else if let token = try? await session.client.http.safeToken(id: assetID),
                  let chain = try await session.client.chains.fetch(id: token.chainID)
         {
            let item = MixinTokenItem(token: token, balance: "0", isHidden: false, chain: chain)
            return BalancedSwapToken(tokenItem: item)
        } else {
            return nil
        }
    }
    
    override func balancedSwapTokens(
        from swappableTokens: [SwapToken]
    ) async throws -> OrderedDictionary<String, BalancedSwapToken> {
        let ids = swappableTokens.map(\.assetID)
        let availableTokens = try await session.client.tokenItems(with: ids)
            .reduce(into: [:]) { result, item in
                result[item.assetID] = item
            }
        let prices = try await session.client.currentPrices(assetIDs: ids)
        return swappableTokens.reduce(into: OrderedDictionary()) { result, token in
            let marketPrice: Decimal? = if let value = prices[token.assetID] {
                Decimal(string: value, locale: .enUSPOSIX)
            } else {
                nil
            }
            result[token.assetID] = if let item = availableTokens[token.assetID] {
                BalancedSwapToken(
                    token: token,
                    balance: item.decimalBalance,
                    usdPrice: marketPrice ?? item.decimalUSDPrice,
                    isMalicious: false,
                )
            } else {
                BalancedSwapToken(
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
        let amount = withUnsafePointer(
            to: sendToken.decimalBalance * multiplier
        ) { amount in
            var rounded: Decimal = 0
            NSDecimalRound(&rounded, amount, Int(MixinToken.internalPrecision), .down)
            return rounded
        }
        if amount >= MixinToken.minimalAmount {
            pricingModel.sendAmount = amount
            amountInputCell?.updateSendAmountTextField(amount: amount)
            startQuoteRequesterIfAvailable()
            reloadSections()
        }
    }
    
    private func reviewSimpleOrder(reviewButton: RoundedButton) {
        guard let quote else {
            return
        }
        reviewButton.isBusy = true
        let request = SwapRequest(
            payer: session.client.userID,
            walletId: nil,
            sendToken: quote.sendToken,
            sendAmount: quote.sendAmount,
            receiveToken: quote.receiveToken,
            source: .mixin,
            slippage: 0.01,
            payload: quote.payload,
            withdrawalDestination: nil,
            referral: referral,
        )
        Task {
            do {
                let response = try await session.route.spot.swap(request: request)
                guard
                    let tx = response.tx,
                    quote.sendToken.assetID == response.quote.inputMint,
                    quote.receiveToken.assetID == response.quote.outputMint,
                    let sendAmount = Decimal(string: response.quote.inAmount, locale: .enUSPOSIX),
                    let receiveAmount = Decimal(string: response.quote.outAmount, locale: .enUSPOSIX)
                else {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.invalid_payment_link())
                    reviewButton.isBusy = false
                    return
                }
                let context = Payment.TradeContext(
                    mode: .simple,
                    sendToken: quote.sendToken,
                    sendAmount: sendAmount,
                    receiveToken: quote.receiveToken,
                    receiveAmount: receiveAmount,
                )
                session.urlRouter.open(tx, order: .swap(context), on: self) { message in
                    if let message {
                        showAutoHiddenHud(style: .error, text: message)
                    }
                    reviewButton.isBusy = false
                }
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
                reviewButton.isBusy = false
            }
        }
        EventReporting.report(event: .tradeSpotPreview)
    }
    
    private func reviewAdvancedOrder(reviewButton: RoundedButton) {
        guard
            let sendToken,
            let sendAmount = pricingModel.sendAmount,
            let receiveToken,
            let receiveAmount = pricingModel.receiveAmount
        else {
            return
        }
        reviewButton.isBusy = true
        let request = MixinLimitOrderRequest(
            walletID: session.client.userID,
            assetID: sendToken.assetID,
            amount: sendAmount,
            receiveAssetID: receiveToken.assetID,
            expectedReceiveAmount: receiveAmount,
            expireAt: selectedExpiry.date,
        )
        Task { [selectedExpiry] in
            do {
                let response = try await session.route.spot.createLimitOrder(request: request)
                let context = Payment.TradeContext(
                    mode: .advanced(selectedExpiry),
                    sendToken: sendToken,
                    sendAmount: sendAmount,
                    receiveToken: receiveToken,
                    receiveAmount: receiveAmount,
                )
                session.urlRouter.open(response.tx, order: .swap(context), on: self) { message in
                    if let message {
                        showAutoHiddenHud(style: .error, text: message)
                    }
                    reviewButton.isBusy = false
                }
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
                reviewButton.isBusy = false
            }
        }
        EventReporting.report(event: .tradeSpotPreview)
    }
    
}

extension TradeMixinSpotViewController: PendingTradeOrderLoader.Delegate {
    
    func pendingSwapOrder(_ loader: PendingTradeOrderLoader, didLoad orders: [TradeOrder]) async throws {
        switch mode {
        case .simple:
            break
        case .advanced:
            let tokens = try await TradeOrderTokenLoader(session: session).tradeOrderTokens(orders: orders)
            let viewModels = orders.map { order in
                TradeOrderViewModel(
                    order: order,
                    wallet: .privacy,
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
