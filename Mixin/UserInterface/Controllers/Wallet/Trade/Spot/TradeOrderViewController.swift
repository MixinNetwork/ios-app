import UIKit
import MixinFoundation
import MixinClient

final class TradeOrderViewController: UITableViewController {
    
    let session: SignedInSession
    
    private var viewModel: TradeOrderViewModel
    private var actions: [Action] = []
    private var infoRows: [InfoRow] = []
    private var loader: PendingTradeOrderLoader?
    
    init(session: SignedInSession, viewModel: TradeOrderViewModel) {
        self.session = session
        self.viewModel = viewModel
        super.init(style: .insetGrouped)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = R.color.background_secondary()
        
        title = R.string.localizable.order_details()
        navigationItem.titleView = WalletIdentifyingNavigationTitleView(
            title: R.string.localizable.order_details(),
            wallet: viewModel.wallet
        )
        navigationItem.rightBarButtonItem = .customerService(target: self, action: #selector(presentCustomerService(_:)))
        
        tableView.backgroundColor = R.color.background_secondary()
        tableView.register(R.nib.tradeOrderHeaderCell)
        tableView.register(R.nib.multipleAssetChangeCell)
        tableView.register(R.nib.authenticationPreviewInfoCell)
        tableView.register(R.nib.authenticationPreviewWalletCell)
        tableView.register(R.nib.authenticationPreviewCompactInfoCell)
        tableView.register(R.nib.tradeOrderIDCell)
        tableView.separatorStyle = .none
        tableView.allowsSelection = false
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadOrderIfContains(_:)),
            name: Web3Store.Orders.didSaveNotification,
            object: nil
        )
        reloadData(viewModel: viewModel)
        switch viewModel.state.knownCase {
        case .created, .pending:
            if let type = viewModel.type.knownCase {
                loader = PendingTradeOrderLoader(
                    session: session,
                    behavior: .watchOrder(id: viewModel.orderID, type: type)
                )
            }
        default:
            break
        }
        
        EventReporting.report(event: .tradeSpotOrderDetail)
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        loader?.start(after: 0)
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        loader?.pause()
    }
    
    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .header:
            1
        case .info:
            infoRows.count
        }
    }
    
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch Section(rawValue: indexPath.section)! {
        case .header:
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.trade_order_header, for: indexPath)!
            cell.load(viewModel: viewModel)
            cell.actionView.delegate = self
            cell.actionView.actions = actions.map { $0.asPillAction() }
            return cell
        case .info:
            switch infoRows[indexPath.row] {
            case .paid:
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.multiple_asset_change, for: indexPath)!
                cell.titleLabel.text = R.string.localizable.swap_order_paid().uppercased()
                cell.reloadData(changes: [viewModel.paying], style: .outgoing)
                cell.contentTopConstraint.constant = 20
                cell.contentLeadingConstraint.constant = 16
                cell.contentTrailingConstraint.constant = 16
                cell.delegate = self
                return cell
            case .receives:
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.multiple_asset_change, for: indexPath)!
                switch viewModel.state.knownCase {
                case .created, .pending, .failed, .cancelling, .cancelled, .expired, .none:
                    cell.titleLabel.text = R.string.localizable.estimated_receive().uppercased()
                    cell.reloadData(changes: viewModel.receivings, style: .tertiary)
                case .success:
                    cell.titleLabel.text = R.string.localizable.swap_order_received().uppercased()
                    cell.reloadData(changes: viewModel.receivings, style: .incoming)
                }
                cell.contentTopConstraint.constant = 10
                cell.contentLeadingConstraint.constant = 16
                cell.contentTrailingConstraint.constant = 16
                cell.delegate = self
                return cell
            case let .filling(filling):
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_info, for: indexPath)!
                cell.captionLabel.text = R.string.localizable.trade_filled().uppercased()
                cell.setPrimaryLabel(usesBoldFont: false)
                cell.primaryLabel.text = filling.percentage
                cell.secondaryLabel.text = filling.amount
                cell.trailingContent = nil
                cell.contentLeadingConstraint.constant = 16
                cell.contentTrailingConstraint.constant = 16
                return cell
            case .price:
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_info, for: indexPath)!
                cell.captionLabel.text = switch viewModel.type.knownCase {
                case .swap, .none:
                    R.string.localizable.price().uppercased()
                case .limit:
                    R.string.localizable.limit_price().uppercased()
                }
                cell.primaryLabel.text = viewModel.receivePrice
                cell.secondaryLabel.text = viewModel.sendPrice
                cell.setPrimaryLabel(usesBoldFont: false)
                cell.trailingContent = nil
                cell.contentLeadingConstraint.constant = 16
                cell.contentTrailingConstraint.constant = 16
                return cell
            case .wallet:
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_wallet, for: indexPath)!
                cell.captionLabel.text = R.string.localizable.wallet().uppercased()
                switch viewModel.wallet {
                case .privacy:
                    cell.nameLabel.text = R.string.localizable.privacy_wallet()
                    cell.iconImageView.isHidden = false
                case .common(let wallet):
                    cell.nameLabel.text = wallet.name
                    cell.iconImageView.isHidden = true
                case .safe(let wallet):
                    cell.nameLabel.text = wallet.name
                    cell.iconImageView.isHidden = true
                }
                cell.contentLeadingConstraint.constant = 16
                cell.contentTrailingConstraint.constant = 16
                return cell
            case let .expiration(expiration):
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_compact_info, for: indexPath)!
                cell.captionLabel.text = R.string.localizable.trade_expiration().uppercased()
                cell.setContent(expiration)
                cell.contentLeadingConstraint.constant = 16
                cell.contentTrailingConstraint.constant = 16
                return cell
            case .type:
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_compact_info, for: indexPath)!
                cell.captionLabel.text = R.string.localizable.type().uppercased()
                cell.setContent(viewModel.type.localizedDescription)
                cell.contentLeadingConstraint.constant = 16
                cell.contentTrailingConstraint.constant = 16
                return cell
            case .createdAt:
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_compact_info, for: indexPath)!
                cell.captionLabel.text = R.string.localizable.created().uppercased()
                cell.setContent(viewModel.createdAtRepresentation)
                cell.contentLeadingConstraint.constant = 16
                cell.contentTrailingConstraint.constant = 16
                return cell
            case .orderID:
                let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.trade_order_id, for: indexPath)!
                cell.contentLabel.text = viewModel.orderID
                cell.delegate = self
                return cell
            }
        }
    }
    
    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 0 ? 10 : .leastNormalMagnitude
    }
    
    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        nil
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(session: session, reportingTags: ["source": "trade_detail"])
    }
    
    @objc private func reloadOrderIfContains(_ notification: Notification) {
        guard let orders = notification.userInfo?[Web3Store.Orders.ordersUserInfoKey] as? [TradeOrder] else {
            return
        }
        guard let order = orders.first(where: { $0.orderID == viewModel.orderID }) else {
            return
        }
        let newViewModel = TradeOrderViewModel(
            order: order,
            wallet: viewModel.wallet,
            payToken: viewModel.payToken,
            receiveToken: viewModel.receiveToken
        )
        reloadData(viewModel: newViewModel)
    }
    
    private func reloadData(viewModel: TradeOrderViewModel) {
        self.viewModel = viewModel
        self.actions = switch viewModel.type.knownCase {
        case .limit:
            switch viewModel.state.knownCase {
            case .created, .pending:
                [.cancelOrder, .sharePair]
            case .none, .success, .failed, .cancelling, .cancelled, .expired:
                [.tradeAgain, .sharePair]
            }
        case .swap, .none:
            [.tradeAgain, .sharePair]
        }
        self.infoRows = InfoRow.rows(viewModel: viewModel)
        self.tableView.reloadData()
    }
    
}

extension TradeOrderViewController: PillActionView.Delegate {
    
    func pillActionView(_ view: PillActionView, didSelectActionAtIndex index: Int) {
        switch actions[index] {
        case .tradeAgain:
            if let navigationController {
                var viewControllers = navigationController.viewControllers
                if let index = viewControllers.lastIndex(where: { $0 is TradeViewController }) {
                    viewControllers.removeLast(viewControllers.count - index)
                }
                let trading: TradeViewController.Trading
                switch viewModel.type.knownCase {
                case .limit:
                    trading = .advancedSpot
                case .swap, .none:
                    trading = .simpleSpot
                }
                UserOperationAnalytics.tradeSource = .tradeDetail
                let trade = TradeViewController(
                    session: session,
                    wallet: viewModel.wallet,
                    trading: trading,
                    sendAssetID: viewModel.payAssetID,
                    receiveAssetID: viewModel.receiveAssetID,
                    referral: nil
                )
                if let trade {
                    viewControllers.append(trade)
                    navigationController.setViewControllers(viewControllers, animated: true)
                }
            }
        case .cancelOrder:
            let hud = Hud()
            hud.show(style: .busy, text: "")
            Task { [session, viewModel] in
                do {
                    let order = try await session.route.spot.cancelLimitOrder(id: viewModel.orderID)
                    try await session.web3Store.orders.save(orders: [order], alongsideTransaction: nil)
                    hud.hide()
                } catch {
                    hud.set(style: .error, text: error.localizedDescription)
                    hud.scheduleAutoHidden()
                }
            }
        case .sharePair:
            guard let navigationController else {
                return
            }
            let hud = Hud()
            hud.show(style: .busy, text: "")
            let oneSideStablecoinPair = OneSideStablecoinPair(order: viewModel)
            let focusAssetID, focusAssetSymbol, buyAction, sellAction: String
            if let pair = oneSideStablecoinPair {
                focusAssetID = pair.nonStablecoinAssetID
                focusAssetSymbol = pair.nonStablecoinSymbol
                buyAction = "mixin://mixin.one/trade?type=\(viewModel.type.rawValue)&input=\(pair.stablecoinAssetID)&output=\(pair.nonStablecoinAssetID)"
                sellAction = "mixin://mixin.one/trade?type=\(viewModel.type.rawValue)&input=\(pair.nonStablecoinAssetID)&output=\(pair.stablecoinAssetID)"
            } else {
                focusAssetID = viewModel.receiveAssetID
                focusAssetSymbol = viewModel.receiveSymbol
                buyAction = "mixin://mixin.one/trade?type=\(viewModel.type.rawValue)&input=\(viewModel.payAssetID)&output=\(viewModel.receiveAssetID)"
                sellAction = "mixin://mixin.one/trade?type=\(viewModel.type.rawValue)&input=\(viewModel.receiveAssetID)&output=\(viewModel.payAssetID)"
            }
            Task { [session, viewModel] in
                let market = try? await session.route.markets.market(id: focusAssetID)
                hud.hide()
                let currency = session.client.fiatCurrency
                let description: String? = if let market {
                    """
                    🔥 \(market.name) (\(market.symbol))
                    
                    📈 \(R.string.localizable.market_cap()): \(market.localizedMarketCap(currency: currency))
                    🏷️ \(R.string.localizable.price()): \(market.localizedPrice(currency: currency))
                    💰 \(R.string.localizable.price_change_24h()): \(market.localizedPriceChangePercentage24H)
                    """
                } else {
                    """
                    🏷️ \(R.string.localizable.price()): \(viewModel.receivePrice ?? "Unknown")
                    """
                }
                let actions: [AppCardData.V1Content.Action] = [
                    .init(
                        action: buyAction,
                        color: "#50BD5C",
                        label: R.string.localizable.buy_token(focusAssetSymbol)
                    ),
                    .init(
                        action: sellAction,
                        color: "#DB454F",
                        label: R.string.localizable.sell_token(focusAssetSymbol)
                    ),
                    .init(
                        action: "mixin://mixin.one/markets/\(focusAssetID)",
                        color: "#3D75E3",
                        label: focusAssetSymbol + " " + R.string.localizable.market()
                    )
                ]
                let content = AppCardData.V1Content(
                    appID: BotUserID.mixinRoute,
                    cover: nil,
                    title: R.string.localizable.trade() + " " + viewModel.exchangingSymbolRepresentation,
                    description: description,
                    actions: actions,
                    updatedAt: nil,
                    isShareable: true
                )
                let receiverSelector = MessageReceiverViewController(session: session, content: .appCard(.v1(content)))
                navigationController.pushViewController(receiverSelector, animated: true)
            }
        }
    }
    
}

extension TradeOrderViewController: MultipleAssetChangeCell.Delegate {
    
    func multipleAssetChangeCell(_ cell: MultipleAssetChangeCell, didSelectRowAt index: Int) {
        guard
            let navigationController,
            let indexPath = tableView.indexPath(for: cell),
            indexPath.section == Section.info.rawValue
        else {
            return
        }
        let assetID: String
        switch infoRows[indexPath.row] {
        case .paid:
            guard index == 0, let token = viewModel.paying.token else {
                return
            }
            assetID = token.assetID
        case .receives:
            guard viewModel.receivings.indices.contains(index), let token = viewModel.receivings[index].token else {
                return
            }
            assetID = token.assetID
        default:
            return
        }
        switch viewModel.wallet {
        case .safe:
            return
        case .privacy:
            var viewControllers = navigationController.viewControllers
            if let index = viewControllers.firstIndex(where: { $0 is MixinTokenViewController }) {
                viewControllers.removeSubrange((index + 1)..<viewControllers.endIndex)
                if let tokenViewController = viewControllers[index] as? MixinTokenViewController,
                   tokenViewController.token.assetID == assetID
                {
                    navigationController.setViewControllers(viewControllers, animated: true)
                    return
                } else {
                    viewControllers.removeLast()
                }
            }
            Task { [session] in
                do {
                    guard let token = try await session.client.tokenItem(assetID: assetID) else {
                        return
                    }
                    let viewController = MixinTokenViewController(session: session, token: token)
                    viewControllers.append(viewController)
                    navigationController.setViewControllers(viewControllers, animated: true)
                } catch {
                    session.client.logs.reportWalletError(error, category: "TradeOrderViewController")
                }
            }
        case .common(let wallet):
            var viewControllers = navigationController.viewControllers
            if let index = viewControllers.firstIndex(where: { $0 is Web3TokenViewController }) {
                viewControllers.removeSubrange((index + 1)..<viewControllers.endIndex)
                if let tokenViewController = viewControllers[index] as? Web3TokenViewController,
                   tokenViewController.token.assetID == assetID,
                   tokenViewController.token.walletID == wallet.walletID
                {
                    navigationController.setViewControllers(viewControllers, animated: true)
                    return
                } else {
                    viewControllers.removeLast()
                }
            }
            Task { [session] in
                do {
                    guard let token = try await session.web3Store.tokens.token(walletID: wallet.walletID, assetID: assetID) else {
                        return
                    }
                    let availability: Web3Wallet.Availability = if try await wallet.hasSecret(client: session.client) {
                        .always
                    } else {
                        Web3Wallet.Availability(
                            wallet: wallet,
                            importedSecret: nil,
                            supportedChainIDs: try await session.web3Store.addresses.chainIDs(walletID: wallet.walletID),
                        )
                    }
                    let viewController = Web3TokenViewController(
                        session: session,
                        wallet: wallet,
                        token: token,
                        availability: availability,
                    )
                    viewControllers.append(viewController)
                    navigationController.setViewControllers(viewControllers, animated: true)
                } catch {
                    session.client.logs.reportWalletError(error, category: "TradeOrderViewController")
                }
            }
        }
    }
    
}

extension TradeOrderViewController: TradeOrderIDCell.Delegate {
    
    func tradeOrderIDCellRequestCopy(_ cell: TradeOrderIDCell) {
        UIPasteboard.general.string = viewModel.orderID
        showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
    }
    
}

extension TradeOrderViewController {
    
    private enum Section: Int, CaseIterable {
        case header
        case info
    }
    
    private enum Action {
        
        case tradeAgain
        case cancelOrder
        case sharePair
        
        func asPillAction() -> PillActionView.Action {
            switch self {
            case .tradeAgain:
                    .init(title: R.string.localizable.trade_again())
            case .cancelOrder:
                    .init(title: R.string.localizable.cancel_order(), style: .destructive)
            case .sharePair:
                    .init(title: R.string.localizable.share_pair())
            }
        }
        
    }
    
    private enum InfoRow {
        
        case paid
        case receives
        case filling(TradeOrderViewModel.Filling)
        case price
        case wallet
        case expiration(String)
        case type
        case createdAt
        case orderID
        
        static func rows(viewModel: TradeOrderViewModel) -> [InfoRow] {
            var rows: [InfoRow] = [.paid, .receives]
            if let filling = viewModel.filling {
                rows.append(.filling(filling))
            }
            rows.append(contentsOf: [.price, .wallet])
            if let expiration = viewModel.expiration {
                rows.append(.expiration(expiration))
            }
            rows.append(contentsOf: [.type, .createdAt, .orderID])
            return rows
        }
        
    }
    
    private struct OneSideStablecoinPair {
        
        let stablecoinAssetID: String
        let stablecoinSymbol: String
        let nonStablecoinAssetID: String
        let nonStablecoinSymbol: String
        
        init?(order: TradeOrderViewModel) {
            let payingStablecoin = AssetID.stablecoins.contains(order.payAssetID)
            let receivingStablecoin = AssetID.stablecoins.contains(order.receiveAssetID)
            if payingStablecoin && !receivingStablecoin {
                stablecoinAssetID = order.payAssetID
                stablecoinSymbol = order.paySymbol
                nonStablecoinAssetID = order.receiveAssetID
                nonStablecoinSymbol = order.receiveSymbol
            } else if !payingStablecoin && receivingStablecoin {
                stablecoinAssetID = order.receiveAssetID
                stablecoinSymbol = order.receiveSymbol
                nonStablecoinAssetID = order.payAssetID
                nonStablecoinSymbol = order.paySymbol
            } else {
                return nil
            }
        }
        
    }
    
}
