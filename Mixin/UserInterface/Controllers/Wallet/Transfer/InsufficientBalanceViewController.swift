import UIKit
import MixinServices

final class InsufficientBalanceViewController: WalletIdentifyingAuthenticationPreviewViewController {
    
    enum Intent {
        case privacyWalletTransfer(BalanceRequirement)
        case withdraw(withdrawing: BalanceRequirement, fee: BalanceRequirement)
        case commonWalletTransfer(wallet: Web3Wallet, transferring: BalanceRequirement, fee: BalanceRequirement)
        case commonWalletTrade(wallet: Web3Wallet, sol: Web3TokenItem, reason: Solana.RentExemptionFailedReason)
        case externalWeb3Transaction(wallet: Web3Wallet, fee: BalanceRequirement)
    }
    
    enum Receiver {
        case transfer(Payment.TransferDestination)
        case withdrawal(Payment.WithdrawalDestination)
        case address(String?, label: AddressLabel?)
    }
    
    override var tableViewStyle: UITableView.Style {
        .insetGrouped
    }
    
    private let intent: Intent
    private let receiver: Receiver?
    private let insufficientToken: any (ValuableToken & OnChainToken)
    private let swappableStablecoinAssetIDs: Set<String> = [
        AssetID.erc20USDT, AssetID.tronUSDT, AssetID.polygonUSDT,
        AssetID.bep20USDT, AssetID.solanaUSDT,
        AssetID.erc20USDC, AssetID.solanaUSDC, AssetID.baseUSDC,
        AssetID.polygonUSDC, AssetID.bep20USDC,
    ]
    
    private var swappingFromAssetID: String?
    
    init(intent: Intent, receiver: Receiver?) {
        self.intent = intent
        self.receiver = receiver
        self.insufficientToken = switch intent {
        case let .privacyWalletTransfer(requirement), let .externalWeb3Transaction(_, requirement):
            requirement.token
        case let .withdraw(primary, fee), let .commonWalletTransfer(_, primary, fee):
            if !primary.isSufficient {
                primary.token
            } else {
                fee.token
            }
        case let .commonWalletTrade(_, sol, _):
            sol
        }
        switch intent {
        case .privacyWalletTransfer, .withdraw:
            super.init(wallet: .privacy, warnings: [])
        case let .commonWalletTransfer(wallet, _, _), let .commonWalletTrade(wallet, _, _), let .externalWeb3Transaction(wallet, _):
            super.init(wallet: .common(wallet), warnings: [])
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        tableView.backgroundColor = R.color.background_quaternary()
        tableView.allowsSelection = false
        tableHeaderView.setIcon(token: insufficientToken)
        let title = R.string.localizable.insufficient_balance_symbol(insufficientToken.symbol)
        let subtitle: String
        switch intent {
        case let .privacyWalletTransfer(requirement):
            subtitle = R.string.localizable.transfer_insufficient_balance_count(
                requirement.localizedAmountWithSymbol,
                requirement.token.localizedBalanceWithSymbol,
            )
        case let .withdraw(withdrawing, fee):
            let sameToken = withdrawing.token.assetID == fee.token.assetID
            subtitle = if sameToken {
                R.string.localizable.withdraw_aggregated_insufficient_balance_count(
                    withdrawing.localizedAmountWithSymbol,
                    fee.localizedAmountWithSymbol,
                    fee.token.localizedBalanceWithSymbol,
                )
            } else if !withdrawing.isSufficient {
                R.string.localizable.withdraw_insufficient_balance_count(
                    withdrawing.localizedAmountWithSymbol,
                    withdrawing.token.localizedBalanceWithSymbol,
                )
            } else {
                R.string.localizable.withdraw_insufficient_fee_count(
                    fee.localizedAmountWithSymbol,
                    fee.token.localizedBalanceWithSymbol,
                )
            }
        case let .commonWalletTransfer(_, transferring, fee):
            let sameToken = transferring.token.assetID == fee.token.assetID
            subtitle = if sameToken {
                R.string.localizable.transfer_aggregated_insufficient_balance_count(
                    transferring.localizedAmountWithSymbol,
                    fee.localizedAmountWithSymbol,
                    fee.token.localizedBalanceWithSymbol,
                )
            } else if !transferring.isSufficient {
                R.string.localizable.transfer_insufficient_balance_count(
                    transferring.localizedAmountWithSymbol,
                    transferring.token.localizedBalanceWithSymbol,
                )
            } else {
                R.string.localizable.web3_transfer_insufficient_fee_count(
                    fee.localizedAmountWithSymbol,
                    fee.token.localizedBalanceWithSymbol,
                )
            }
        case let .commonWalletTrade(_, _, reason):
            subtitle = reason.localizedDescription
        case let .externalWeb3Transaction(_, fee):
            subtitle = R.string.localizable.web3_transfer_insufficient_fee_count(
                fee.localizedAmountWithSymbol,
                fee.token.localizedBalanceWithSymbol,
            )
        }
        layoutTableHeaderView(title: title, subtitle: subtitle)
        tableHeaderView.titleLabel.textColor = R.color.mixin_red()
        tableHeaderView.subtitleTextView.textColor = R.color.mixin_red()
        
        var rows: [Row]
        switch intent {
        case let .privacyWalletTransfer(requirement):
            rows = [
                .amount(
                    caption: .amount,
                    token: requirement.localizedAmountWithSymbol,
                    fiatMoney: requirement.localizedFiatMoneyAmountWithSymbol,
                    display: .byToken,
                    boldPrimaryAmount: true
                ),
                .amount(
                    caption: .availableBalance,
                    token: requirement.token.localizedBalanceWithSymbol,
                    fiatMoney: requirement.token.localizedFiatMoneyBalance,
                    display: .byToken,
                    boldPrimaryAmount: false
                )
            ]
        case let .withdraw(primary, fee), let .commonWalletTransfer(_, primary, fee):
            let requirements = primary.merging(with: fee)
            if requirements.count == 1, let total = requirements.first {
                rows = [
                    .amount(
                        caption: .amount,
                        token: primary.localizedAmountWithSymbol,
                        fiatMoney: primary.localizedFiatMoneyAmountWithSymbol,
                        display: .byToken,
                        boldPrimaryAmount: true
                    ),
                    .amount(
                        caption: .fee,
                        token: fee.localizedAmountWithSymbol,
                        fiatMoney: fee.localizedFiatMoneyAmountWithSymbol,
                        display: .byToken,
                        boldPrimaryAmount: true
                    ),
                    .amount(
                        caption: .total,
                        token: total.localizedAmountWithSymbol,
                        fiatMoney: total.localizedFiatMoneyAmountWithSymbol,
                        display: .byToken,
                        boldPrimaryAmount: false
                    ),
                    .amount(
                        caption: .balance,
                        token: total.token.localizedBalanceWithSymbol,
                        fiatMoney: total.token.localizedFiatMoneyBalance,
                        display: .byToken,
                        boldPrimaryAmount: false
                    ),
                ]
            } else {
                if !primary.isSufficient {
                    rows = [
                        .amount(
                            caption: .amount,
                            token: primary.localizedAmountWithSymbol,
                            fiatMoney: primary.localizedFiatMoneyAmountWithSymbol,
                            display: .byToken,
                            boldPrimaryAmount: true
                        ),
                        .amount(
                            caption: .availableBalance,
                            token: primary.token.localizedBalanceWithSymbol,
                            fiatMoney: primary.token.localizedFiatMoneyBalance,
                            display: .byToken,
                            boldPrimaryAmount: false
                        ),
                    ]
                } else {
                    rows = [
                        .amount(
                            caption: .fee,
                            token: fee.localizedAmountWithSymbol,
                            fiatMoney: fee.localizedFiatMoneyAmountWithSymbol,
                            display: .byToken,
                            boldPrimaryAmount: true
                        ),
                        .amount(
                            caption: .availableBalance,
                            token: fee.token.localizedBalanceWithSymbol,
                            fiatMoney: fee.token.localizedFiatMoneyBalance,
                            display: .byToken,
                            boldPrimaryAmount: false
                        ),
                    ]
                }
            }
        case let .commonWalletTrade(_, sol, _):
            rows = [
                .amount(
                    caption: .availableBalance,
                    token: sol.localizedBalanceWithSymbol,
                    fiatMoney: sol.localizedFiatMoneyBalance,
                    display: .byToken,
                    boldPrimaryAmount: false
                ),
            ]
        case let .externalWeb3Transaction(_, fee):
            rows = [
                .amount(
                    caption: .fee,
                    token: fee.localizedAmountWithSymbol,
                    fiatMoney: fee.localizedFiatMoneyAmountWithSymbol,
                    display: .byToken,
                    boldPrimaryAmount: true
                ),
                .amount(
                    caption: .availableBalance,
                    token: fee.token.localizedBalanceWithSymbol,
                    fiatMoney: fee.token.localizedFiatMoneyBalance,
                    display: .byToken,
                    boldPrimaryAmount: false
                )
            ]
        }
        
        switch receiver {
        case let .transfer(destination):
            switch destination {
            case let .user(user):
                rows.append(.receivers([user], threshold: nil))
            case let .multisig(threshold, users):
                rows.append(.receivers(users, threshold: threshold))
            case let .mainnet(_, address):
                rows.append(.mainnetReceiver(address))
            }
        case let .withdrawal(destination):
            switch destination {
            case let .address(address):
                rows.append(.address(
                    caption: .receiver,
                    address: address.fullRepresentation,
                    label: .addressBook(address.label),
                ))
            case let .temporary(address):
                rows.append(.address(caption: .receiver, address: address.fullRepresentation, label: nil))
            case let .commonWallet(wallet, address):
                rows.append(.address(
                    caption: .receiver,
                    address: address.fullRepresentation,
                    label: .wallet(.common(wallet)),
                ))
            case let .safeWallet(wallet):
                rows.append(.wallet(caption: .receiver, wallet: .safe(wallet), threshold: nil))
            }
        case let .address(address, label):
            switch label {
            case .wallet(.privacy):
                rows.append(.wallet(caption: .receiver, wallet: .privacy, threshold: nil))
            case let .wallet(.safe(wallet)):
                rows.append(.wallet(caption: .receiver, wallet: .safe(wallet), threshold: nil))
            case let .contact(user):
                if let address, !address.isEmpty {
                    rows.append(.commonWalletReceiver(user: user, address: address))
                } else {
                    rows.append(.receivers([user], threshold: nil))
                }
            case .wallet(.common), .addressBook, .none:
                if let address, !address.isEmpty {
                    rows.append(.address(caption: .receiver, address: address, label: label))
                }
            }
        case .none:
            break
        }
        
        if let network = insufficientToken.depositNetworkName {
            rows.append(
                .info(caption: .network, content: network, action: nil)
            )
        }
        
        reloadData(with: rows)
        
        let canSuggestStablecoinSwap: Bool = switch intent {
        case .privacyWalletTransfer, .withdraw:
            AssetID.stablecoins.contains(insufficientToken.assetID)
        case .commonWalletTransfer, .commonWalletTrade, .externalWeb3Transaction:
            AssetID.stablecoins.contains(insufficientToken.assetID)
                && Web3Chain.isWeb3SwapSupported(chainID: insufficientToken.chainID)
        }
        if canSuggestStablecoinSwap {
            let currentToken = insufficientToken
            let fromAssetIDs: Set<String> = switch intent {
            case .privacyWalletTransfer, .withdraw:
                swappableStablecoinAssetIDs.subtracting([currentToken.assetID])
            case .commonWalletTransfer, .commonWalletTrade, .externalWeb3Transaction:
                swappableStablecoinAssetIDs.subtracting([currentToken.assetID, AssetID.tronUSDT])
            }
            DispatchQueue.global().async { [intent, weak self] in
                let mostValuableStablecoin: (any ValuableToken)? = switch intent {
                case .privacyWalletTransfer, .withdraw:
                    TokenDAO.shared.greatestBalanceToken(assetIDs: fromAssetIDs)
                case .commonWalletTransfer, .commonWalletTrade, .externalWeb3Transaction:
                    if let walletID = (currentToken as? Web3TokenItem)?.walletID {
                        Web3TokenDAO.shared.greatestBalanceToken(walletID: walletID, assetIDs: fromAssetIDs)
                    } else {
                        nil
                    }
                }
                DispatchQueue.main.async {
                    guard let self else {
                        return
                    }
                    if let mostValuableStablecoin {
                        self.swappingFromAssetID = mostValuableStablecoin.assetID
                        self.loadSwapUSDTView()
                    } else {
                        self.loadActionsTrayView()
                    }
                }
            }
        } else {
            loadActionsTrayView()
        }
    }
    
    override func loadInitialTrayView(animated: Bool) {
        // Don't load default tray view
    }
    
    override func layoutTableHeaderView() {
        tableHeaderView.style = .insetted(margin: tableView.layoutMargins.left)
        super.layoutTableHeaderView()
    }
    
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = super.tableView(tableView, cellForRowAt: indexPath)
        switch cell {
        case let cell as AuthenticationPreviewInfoCell:
            if indexPath.row == 0 {
                cell.contentTopConstraint.constant = 20
            }
            cell.contentLeadingConstraint.constant = 16
            cell.contentTrailingConstraint.constant = 16
        case let cell as AuthenticationPreviewCompactInfoCell:
            if indexPath.row == rows.count - 1 {
                cell.contentBottomConstraint.constant = 20
            }
            cell.contentLeadingConstraint.constant = 16
            cell.contentTrailingConstraint.constant = 16
        case let cell as AuthenticationPreviewWalletCell:
            cell.contentLeadingConstraint.constant = 16
            cell.contentTrailingConstraint.constant = 16
        case let cell as PaymentUserGroupCell:
            cell.contentLeadingConstraint.constant = 16
            cell.contentTrailingConstraint.constant = 16
        case let cell as CommonWalletReceiverCell:
            cell.contentLeadingConstraint.constant = 16
            cell.contentTrailingConstraint.constant = 16
        default:
            break
        }
        return cell
    }
    
    @objc private func loadActionsTrayView() {
        loadDoubleButtonTrayView(
            leftTitle: R.string.localizable.cancel(),
            leftAction: #selector(close(_:)),
            rightTitle: R.string.localizable.add_token(insufficientToken.symbol),
            rightAction: #selector(addToken(_:)),
            animation: trayView == nil ? .none : .vertical
        )
        trayView?.backgroundColor = R.color.background_quaternary()
    }
    
    @objc private func addToken(_ sender: Any) {
        if let token = insufficientToken as? Web3TokenItem,
           !Web3Chain.isWeb3SwapSupported(chainID: token.chainID),
           let wallet = Web3WalletDAO.shared.wallet(id: token.walletID)
        {
            let deposit = DepositViewController(
                wallet: wallet,
                token: token,
                switchingBetweenNetworks: false,
            )
            presentingViewController?.dismiss(animated: true) { [onDismiss] in
                onDismiss?()
                UIApplication.shared.homeNavigationController?.pushViewController(deposit, animated: true)
            }
            return
        }
        let selector = AddTokenMethodSelectorViewController(token: insufficientToken)
        selector.delegate = self
        present(selector, animated: true, completion: onDismiss)
    }
    
    @objc private func trade(_ sender: Any) {
        guard let from = swappingFromAssetID else {
            return
        }
        let to = insufficientToken.assetID
        let trade = switch intent {
        case .privacyWalletTransfer, .withdraw:
            TradeViewController(
                wallet: .privacy,
                trading: .simpleSpot,
                sendAssetID: from,
                receiveAssetID: to,
                referral: nil
            )
        case let .commonWalletTransfer(wallet, _, _),
             let .commonWalletTrade(wallet, _, _),
             let .externalWeb3Transaction(wallet, _):
            TradeViewController(
                wallet: .common(wallet),
                trading: .simpleSpot,
                sendAssetID: from,
                receiveAssetID: to,
                referral: nil
            )
        }
        guard let trade else {
            return
        }
        presentingViewController?.dismiss(animated: true) { [onDismiss] in
            onDismiss?()
            UIApplication.shared.homeNavigationController?.pushViewController(trade, animated: true)
        }
    }
    
    private func loadSwapUSDTView() {
        loadDialogTrayView(animation: .vertical) { view in
            view.backgroundColor = R.color.background_quaternary()
            view.iconImageView.image = R.image.ic_warning()?.withRenderingMode(.alwaysTemplate)
            view.titleLabel.text = R.string.localizable.swap_usdt_hint()
            view.leftButton.setTitle(R.string.localizable.cancel(), for: .normal)
            view.leftButton.addTarget(self, action: #selector(loadActionsTrayView), for: .touchUpInside)
            view.rightButton.setTitle(R.string.localizable.trade(), for: .normal)
            view.rightButton.addTarget(self, action: #selector(trade(_:)), for: .touchUpInside)
            view.style = .yellow
        }
    }
    
}

extension InsufficientBalanceViewController: AddTokenMethodSelectorViewController.Delegate {
    
    func addTokenMethodSelectorViewController(
        _ viewController: AddTokenMethodSelectorViewController,
        didPickMethod method: AddTokenMethodSelectorViewController.Method
    ) {
        let next: UIViewController?
        switch insufficientToken {
        case let token as MixinTokenItem:
            next = switch method {
            case .trade:
                TradeViewController(
                    wallet: .privacy,
                    trading: .simpleSpot,
                    sendAssetID: nil,
                    receiveAssetID: token.assetID,
                    referral: nil
                )
            case .deposit:
                DepositViewController(token: token, switchingBetweenNetworks: false)
            }
        case let token as Web3TokenItem:
            guard let wallet = Web3WalletDAO.shared.wallet(id: token.walletID) else {
                return
            }
            switch method {
            case .trade:
                guard Web3Chain.isWeb3SwapSupported(chainID: token.chainID) else {
                    return
                }
                next = TradeViewController(
                    wallet: .common(wallet),
                    trading: .simpleSpot,
                    sendAssetID: nil,
                    receiveAssetID: token.assetID,
                    referral: nil
                )
            case .deposit:
                next = DepositViewController(
                    wallet: wallet,
                    token: token,
                    switchingBetweenNetworks: false
                )
            }
        default:
            return
        }
        guard let next else {
            return
        }
        presentingViewController?.dismiss(animated: true) {
            UIApplication.shared.homeNavigationController?.pushViewController(next, animated: true)
        }
    }
    
}

extension InsufficientBalanceViewController: Web3PopupViewController {
    
    func reject() {
        // Rejected immediatly after popup, by the caller
    }
    
}
