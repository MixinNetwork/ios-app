import UIKit
import MixinClient

extension URLRouter {
    
    func openTrade(_ trade: TradeURL) {
        switch trade.type {
        case let .trade(trading, input, output):
            UserOperationAnalytics.tradeSource = .scheme
            if let controller = TradeViewController(
                session: session,
                wallet: .privacy,
                trading: trading,
                sendAssetID: input,
                receiveAssetID: output ?? AssetID.erc20USDT,
                referral: trade.referral,
            ) {
                navigationController?.pushViewController(controller, animated: true)
            }
        case .perpsMarket(let id):
            withProgress {
                let viewModel = try await loadPerpetualMarket(id: id)
                let controller = PerpetualMarketViewController(
                    session: session,
                    wallet: .privacy,
                    viewModel: viewModel,
                )
                navigationController?.pushViewController(controller, animated: true)
                EventReporting.report(event: .marketDetail, tags: ["type": "perps", "source": "schema"])
            }
        case let .perpsAddMargin(id, value):
            withProgress {
                guard let market = try await session.perpsStore.markets.market(marketID: id),
                      let position = try await session.perpsStore.positions.position(marketID: id) else {
                    throw RouteError(R.string.localizable.not_found())
                }
                let controller = AddToPerpsPositionViewController(
                    session: session,
                    wallet: .privacy,
                    adding: .margin,
                    marketViewModel: PerpetualMarketViewModel(market: market),
                    positionViewModel: PerpetualPositionViewModel(wallet: .privacy, position: position),
                    source: .addMargin(value),
                    presentMarketViewOnSuccess: true,
                )
                home?.present(controller, animated: true)
            }
        case .perpsOpen(let leader):
            withProgress {
                let viewModel = try await loadPerpetualMarket(id: leader.marketID)
                if let position = try await session.perpsStore.positions.position(marketID: leader.marketID) {
                    let failure = OpenPerpetualPositionFailedViewController(
                        session: session,
                        wallet: .privacy,
                        viewModel: viewModel,
                        openedPosition: position,
                        leaderPosition: leader,
                        presentMarketViewOnSuccess: false,
                    )
                    navigationController?.present(failure, animated: true)
                } else if let leverage = leader.leverage, let margin = leader.margin {
                    let ids = try await session.route.perps.acceptedOrderAssets()
                    let token: MixinTokenItem
                    if let local = try await session.client.greatestBalanceToken(assetIDs: Set(ids)) {
                        token = local
                    } else if let first = ids.first {
                        token = try await AddressValidator.syncToken(session: session, assetID: first)
                    } else {
                        throw RouteError(R.string.localizable.invalid_parameters())
                    }
                    guard token.decimalBalance >= margin else {
                        let requirement = BalanceRequirement(token: token, amount: margin)
                        let insufficient = InsufficientBalanceViewController(
                            session: session,
                            intent: .privacyWalletTransfer(requirement),
                            receiver: nil,
                        )
                        navigationController?.present(insufficient, animated: true)
                        return
                    }
                    let price = try await session.route.perps.liquidationPrice(
                        action: .open(marketID: leader.marketID, side: leader.side, leverage: leverage),
                        amount: margin,
                    )
                    let request = OpenPerpetualOrderRequest(
                        orderID: leader.orderID,
                        assetID: token.assetID,
                        marketID: viewModel.market.marketID,
                        side: leader.side,
                        amount: margin.formatted(MixinToken.transferCanonicalFormatStyle),
                        leverage: leverage,
                        walletID: Wallet.privacy.tradingWalletID(userID: session.client.userID),
                        destination: nil,
                        takeProfitPrice: nil,
                        stopLossPrice: nil,
                        leaderPositionID: leader.id,
                    )
                    let response = try await session.route.perps.openOrder(orderRequest: request)
                    guard let presenter = home?.topPresentedViewController else {
                        return
                    }
                    let context = Payment.PerpsContext(
                        wallet: .privacy,
                        viewModel: viewModel,
                        operation: .open,
                        side: leader.side,
                        leverageMultiplier: Decimal(leverage),
                        liquidationPrice: price,
                        takeProfitPrice: nil,
                        stopLossPrice: nil,
                        presentMarketViewOnSuccess: false,
                        onDismissAfterSuccess: nil,
                    )
                    open(response.paymentURL, order: .perps(context), on: presenter) { message in
                        if let message {
                            showAutoHiddenHud(style: .error, text: message)
                        }
                    }
                } else {
                    let controller = OpenPerpsPositionViewController(
                        session: session,
                        wallet: .privacy,
                        side: leader.side,
                        presentMarketViewOnSuccess: true,
                        viewModel: viewModel,
                        leaderPosition: leader,
                    )
                    navigationController?.pushViewController(controller, animated: true)
                }
            }
        }
    }
    
    private func loadPerpetualMarket(id: String) async throws -> PerpetualMarketViewModel {
        let market = try await session.route.perps.market(marketID: id)
        try await session.perpsStore.markets.save(market: market)
        return PerpetualMarketViewModel(market: market)
    }
    
}
