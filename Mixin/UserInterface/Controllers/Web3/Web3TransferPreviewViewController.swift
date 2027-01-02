import UIKit
import Combine
import MixinClient

final class Web3TransferPreviewViewController: WalletIdentifyingAuthenticationPreviewViewController {
    
    enum Proposer {
        case dapp(Web3DappProposer)
        case user(toAddressLabel: AddressLabel?)
        case speedUp(sender: Web3TransactionViewController)
        case cancel(sender: Web3TransactionViewController)
        
        var analyticDestination: String {
            switch self {
            case .dapp:
                return "dapp"
            case .user:
                return "user"
            case .speedUp:
                return "speed_up"
            case .cancel:
                return "cancel"
            }
        }
    }
    
    
    var manipulateNavigationStackOnFinished = false
    
    private let operation: Web3TransferOperation
    private let proposer: Proposer?
    
    private var stateObserver: AnyCancellable?
    
    init(session: SignedInSession, operation: Web3TransferOperation, proposer: Proposer?) {
        self.operation = operation
        self.proposer = proposer
        super.init(session: session, wallet: .common(operation.wallet), warnings: [])
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    deinit {
        session.client.logs.web3.info(category: "Web3TransferView", message: "\(self) deinited")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let operationContainsSetAuthority: Bool
        if let operation = operation as? ArbitraryTransactionSolanaTransferOperation {
            operationContainsSetAuthority = operation.transactionContainsSetAuthority()
        } else {
            operationContainsSetAuthority = false
        }
        
        if operationContainsSetAuthority {
            tableHeaderView.setIcon(progress: .failure)
        } else {
            tableHeaderView.setIcon { imageView in
                if let operation = operation as? Web3TransferWithWalletConnectOperation {
                    imageView.sd_setImage(with: operation.session.iconURL)
                } else {
                    imageView.image = switch proposer {
                    case .dapp, .none, .user:
                        R.image.web3_sign_transfer()
                    case .speedUp:
                        R.image.speedup_transaction()
                    case .cancel:
                        R.image.cancel_transaction()
                    }
                }
            }
        }
        
        let title = switch proposer {
        case .dapp, .user, .none:
            R.string.localizable.web3_transaction_request()
        case .speedUp:
            R.string.localizable.speed_up_transaction()
        case .cancel:
            R.string.localizable.cancel_transaction()
        }
        if operationContainsSetAuthority {
            let subtitle = R.string.localizable.malicious_instruction_set_authority()
            layoutTableHeaderView(title: title, subtitle: subtitle, style: [])
        } else {
            switch proposer {
            case .dapp, .none:
                let subtitle = R.string.localizable.web3_signing_warning()
                layoutTableHeaderView(title: title, subtitle: subtitle, style: .destructive)
            case .user:
                let subtitle = R.string.localizable.signature_request_from(.mixin)
                layoutTableHeaderView(title: title, subtitle: subtitle, style: [])
            case .speedUp:
                let subtitle = R.string.localizable.speed_up_transaction_description()
                layoutTableHeaderView(title: title, subtitle: subtitle, style: [])
            case .cancel:
                let subtitle = R.string.localizable.cancel_transaction_description()
                layoutTableHeaderView(title: title, subtitle: subtitle, style: [])
            }
        }
        
        var rows: [Row] = []
        
        let balanceChangeIndex: Int?
        let feeIndex: Int?
        if operationContainsSetAuthority {
            balanceChangeIndex = nil
            feeIndex = nil
        } else {
            switch operation.simulationDisplay {
            case .byLocal, .byRemote:
                rows.append(
                    .web3Message(
                        caption: R.string.localizable.estimated_balance_change(),
                        message: R.string.localizable.loading()
                    )
                )
                balanceChangeIndex = 0
                feeIndex = 1
            case .hidden:
                balanceChangeIndex = nil
                feeIndex = 0
            }
            rows.append(
                .amount(
                    caption: .fee,
                    token: R.string.localizable.calculating(),
                    fiatMoney: R.string.localizable.calculating(),
                    display: .byToken,
                    boldPrimaryAmount: false
                )
            )
        }
        
        switch proposer {
        case let .dapp(proposer):
            rows.append(.doubleLineInfo(
                caption: .from,
                primary: proposer.name,
                secondary: .plain(proposer.host),
                infoAction: nil,
            ))
            rows.append(.address(caption: .wallet, address: operation.fromAddress.destination, label: .wallet(.common(operation.wallet))))
        case let .user(toAddressLabel):
            switch toAddressLabel {
            case .wallet(.privacy):
                rows.append(.wallet(caption: .receiver, wallet: .privacy, threshold: nil))
            case .wallet(.safe(let vault)):
                rows.append(.safe(name: vault.name, role: vault.role))
            case .contact(let user):
                if let toAddress = operation.toAddress {
                    rows.append(.commonWalletReceiver(user: user, address: toAddress))
                }
            default:
                if let toAddress = operation.toAddress {
                    rows.append(.address(caption: .receiver, address: toAddress, label: toAddressLabel))
                }
            }
            rows.append(.address(caption: .sender, address: operation.fromAddress.destination, label: .wallet(.common(operation.wallet))))
        case .speedUp, .cancel:
            break
        case .none:
            break
        }
        
        rows.append(.info(caption: .network, content: operation.chain.name, action: nil))
        reloadData(with: rows)
        
        if operationContainsSetAuthority {
            loadSingleButtonTrayView(title: R.string.localizable.reject(), action: #selector(close(_:)))
            return
        }
        
        stateObserver = operation.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.reloadData(state: state)
            }
        reloadData(state: operation.state)
        
        Task {
            var feeIndex = feeIndex
            if case let .byLocal(simulation) = operation.simulationDisplay, let index = balanceChangeIndex {
                // The fee row moves down if there's more than one row of balance change
                let count = await self.showBalanceChange(simulation: simulation, replacingRowAt: index)
                feeIndex = index + count
            }
            if let index = feeIndex {
                do {
                    try await self.loadFee(replacingRowAt: index)
                } catch {
                    session.client.logs.web3.error(category: "Web3TransferView", message: "Load fee: \(error)")
                }
            }
            if case .byRemote = operation.simulationDisplay, let index = balanceChangeIndex {
                await self.loadBalanceChange(replacingRowAt: index)
            }
        }
        EventReporting.report(event: .sendPreview)
    }
    
    override func performAction(with pin: String) {
        Task {
            try? await operation.start(pin: pin)
        }
    }
    
    override func close(_ sender: Any) {
        super.close(sender)
        operation.rejectIfNotSuccess()
    }
    
    override func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        super.presentationControllerDidDismiss(presentationController)
        operation.rejectIfNotSuccess()
    }
    
    override func tableView(_ tableView: UITableView, didSelectRow row: Row) {
        switch row {
        case let .web3Message(_, message):
            guard presentedViewController == nil, transitionCoordinator == nil else {
                return
            }
            let preview = TextPreviewViewController(client: session.client, text: .plain(message))
            present(preview, animated: true)
        case .waivedFee:
            let description = CrossWalletTransactionFreeIntroductionViewController()
            present(description, animated: true)
        default:
            break
        }
    }
    
    @objc func resendTransaction(_ sender: Any) {
        if operation.isResendingTransactionAvailable {
            operation.resendTransaction()
        } else {
            confirm(sender)
        }
    }
    
}

extension Web3TransferPreviewViewController: Web3PopupViewController {
    
    func reject() {
        operation.reject()
    }
    
}

extension Web3TransferPreviewViewController {
    
    private func reloadData(state: Web3TransferOperation.State) {
        var confirmButton: UIButton? {
            (trayView as? AuthenticationPreviewDoubleButtonTrayView)?.rightButton
        }
        
        switch state {
        case .loading:
            confirmButton?.isEnabled = false
        case .unavailable(let reason):
            canDismissInteractively = true
            CATransaction.performWithoutAnimation {
                tableHeaderView.setIcon(progress: .failure)
                layoutTableHeaderView(
                    title: R.string.localizable.speed_up_failed(),
                    subtitle: reason,
                    style: .destructive,
                )
            }
            tableView.setContentOffset(.zero, animated: true)
            loadSingleButtonTrayView(
                title: R.string.localizable.done(),
                action: #selector(close(_:))
            )
        case .ready:
            confirmButton?.isEnabled = true
        case .signing:
            canDismissInteractively = false
            tableHeaderView.setIcon(progress: .busy)
            layoutTableHeaderView(title: R.string.localizable.web3_signing(),
                                  subtitle: R.string.localizable.web3_ensure_trust())
            replaceTrayView(with: nil, animation: .vertical)
        case .signingFailed(let error):
            Task {
                let errorDescription: String
                if PINVerificationFailureHandler.canHandle(error: error) {
                    errorDescription = await PINVerificationFailureHandler.handle(error: error, client: session.client)
                } else {
                    errorDescription = error.localizedDescription
                }
                await MainActor.run {
                    canDismissInteractively = true
                    tableHeaderView.setIcon(progress: .failure)
                    layoutTableHeaderView(
                        title: R.string.localizable.web3_signing_failed(),
                        subtitle: errorDescription,
                        style: .destructive
                    )
                    tableView.setContentOffset(.zero, animated: true)
                    loadDoubleButtonTrayView(
                        leftTitle: R.string.localizable.cancel(),
                        leftAction: #selector(close(_:)),
                        rightTitle: R.string.localizable.retry(),
                        rightAction: #selector(confirm(_:)),
                        animation: .vertical
                    )
                }
            }
        case .sending:
            layoutTableHeaderView(title: R.string.localizable.sending(),
                                  subtitle: R.string.localizable.web3_ensure_trust())
        case .sendingFailed(let error):
            canDismissInteractively = true
            tableHeaderView.setIcon(progress: .failure)
            layoutTableHeaderView(
                title: R.string.localizable.sending_failed(),
                subtitle: error.localizedDescription,
                style: .destructive,
            )
            tableView.setContentOffset(.zero, animated: true)
            if operation.isResendingTransactionAvailable {
                loadDoubleButtonTrayView(leftTitle: R.string.localizable.cancel(),
                                         leftAction: #selector(close(_:)),
                                         rightTitle: R.string.localizable.retry(),
                                         rightAction: #selector(resendTransaction(_:)),
                                         animation: .vertical)
            } else {
                loadSingleButtonTrayView(title: R.string.localizable.got_it(),
                                         action: #selector(close(_:)))
            }
        case .success:
            EventReporting.report(
                event: .sendEnd,
                tags: [
                    "wallet": "web3",
                    "destination": proposer?.analyticDestination ?? "unknown"
                ]
            )
            
            canDismissInteractively = true
            tableHeaderView.setIcon(progress: .success)
            layoutTableHeaderView(
                title: R.string.localizable.sending_success(),
                subtitle: R.string.localizable.web3_signing_data_success()
            )
            tableView.setContentOffset(.zero, animated: true)
            loadSingleButtonTrayView(title: R.string.localizable.done(), action: #selector(close(_:)))
            if manipulateNavigationStackOnFinished,
               let navigationController = UIApplication.shared.homeNavigationController
            {
                let coordinator = transitionCoordinator
                ?? presentedViewController?.transitionCoordinator
                ?? navigationController.transitionCoordinator
                if let coordinator {
                    coordinator.animate(alongsideTransition: nil) { _ in
                        self.manipulateNavigationStack(in: navigationController)
                    }
                } else {
                    manipulateNavigationStack(in: navigationController)
                }
            }
        }
    }
    
    private func loadFee(replacingRowAt index: Int) async throws {
        let fee = if let selectedFee = operation.fee?.selected {
            selectedFee
        } else {
            try await operation.reloadFee().selected
        }
        var feeValue = CurrencyFormatter.localizedString(
            from: fee.amount,
            format: .precision,
            sign: .never,
            symbol: .custom(fee.token.symbol)
        )
        if let fee = fee as? EVMTransferOperation.EVMDisplayFee {
            let feePerGas = CurrencyFormatter.localizedString(
                from: fee.feePerGas,
                format: .precision,
                sign: .never,
                symbol: .custom("Gwei")
            )
            feeValue.append(" (\(feePerGas))")
        }
        let feeCost = fee.localizedFiatMoneyAmount(currency: session.client.fiatCurrency)
        let isFeeWaived: Bool = switch proposer {
        case .user(let label):
            label?.isFeeWaived() ?? false
        case .speedUp, .cancel, .dapp, .none:
            false
        }
        let row: Row = if isFeeWaived {
            .waivedFee(
                token: feeValue,
                fiatMoney: feeCost,
                display: .byToken
            )
        } else {
            .amount(
                caption: .fee,
                token: feeValue,
                fiatMoney: feeCost,
                display: .byToken,
                boldPrimaryAmount: false
            )
        }
        await MainActor.run {
            self.replaceRow(at: index, with: row)
        }
    }
    
    private func loadBalanceChange(replacingRowAt index: Int) async {
        let simulation: TransactionSimulation
        do {
            simulation = try await operation.simulateTransaction()
        } catch {
            simulation = .empty
        }
        await showBalanceChange(simulation: simulation, replacingRowAt: index)
    }
    
    /// Returns the number of rows showing the balance change
    @discardableResult
    private func showBalanceChange(
        simulation: TransactionSimulation,
        replacingRowAt index: Int,
    ) async -> Int {
        let simulationRows = await makeRows(simulation: simulation)
        if let row = simulationRows.first {
            replaceRow(at: index, with: row)
        }
        for (offset, row) in simulationRows.enumerated().dropFirst() {
            insertRow(row, at: index + offset)
        }
        return simulationRows.count
    }
    
    private func makeRows(simulation: TransactionSimulation) async -> [Row] {
        let currency = session.client.fiatCurrency
        var rows: [Row] = []
        
        for approve in simulation.approves ?? [] {
            let token = try? await session.web3Store.tokens.token(
                walletID: operation.wallet.walletID,
                assetID: approve.assetID
            )
            switch approve.amount {
            case .unlimited:
                rows.append(
                    .web3Amount(
                        caption: R.string.localizable.preauthorize_amount(),
                        content: .unlimited,
                        token: token ?? approve,
                        chain: token?.chain
                    )
                )
            case .limited(let value):
                let tokenAmount = CurrencyFormatter.localizedString(
                    from: value,
                    format: .precision,
                    sign: .never
                )
                let fiatMoneyAmount: String? = if let token {
                    CurrencyFormatter.localizedString(
                        from: value * token.decimalUSDPrice * currency.decimalRate,
                        format: .fiatMoneyPrecision,
                        sign: .never,
                        symbol: .currencySymbol(currency)
                    )
                } else {
                    nil
                }
                rows.append(
                    .web3Amount(
                        caption: R.string.localizable.preauthorize_amount(),
                        content: .limited(token: tokenAmount, fiatMoney: fiatMoneyAmount, style: .outgoing),
                        token: token ?? approve,
                        chain: token?.chain
                    )
                )
            }
        }
        
        let changes = simulation.balanceChanges ?? []
        if changes.count == 1, let change = changes.first {
            let decimalAmount = Decimal(string: change.amount, locale: .enUSPOSIX)
            let token = try? await session.web3Store.tokens.token(
                walletID: operation.wallet.walletID,
                assetID: change.assetID
            )
            let tokenAmount = if let decimalAmount, let token {
                decimalAmount.formatted(
                    Decimal.FormatStyle.number
                        .locale(.current)
                        .grouping(.automatic)
                        .sign(strategy: .always(includingZero: false))
                        .precision(.fractionLength(0...Int(token.precision)))
                )
            } else {
                // `Decimal.FormatStyle` returns broken results when precision is undefined
                // Prefers raw value without localization over a trimmed one
                // Tested on iOS 18.7
                if change.amount.hasPrefix("+")
                    || change.amount.hasPrefix("-")
                    || change.amount.isEmpty
                    || change.amount == "0"
                {
                    change.amount
                } else {
                    "+" + change.amount
                }
            }
            let fiatMoneyAmount: String? = if let token, let decimalAmount {
                CurrencyFormatter.localizedString(
                    from: abs(decimalAmount) * token.decimalUSDPrice * currency.decimalRate,
                    format: .fiatMoneyPrecision,
                    sign: .never,
                    symbol: .currencySymbol(currency)
                )
            } else {
                nil
            }
            let style: StyledAssetChange.AmountStyle
            if let decimalAmount, decimalAmount != 0 {
                style = decimalAmount > 0 ? .incoming : .outgoing
            } else {
                style = .primary
            }
            rows.append(
                .web3Amount(
                    caption: R.string.localizable.estimated_balance_change(),
                    content: .limited(token: tokenAmount, fiatMoney: fiatMoneyAmount, style: style),
                    token: token,
                    chain: token?.chain
                )
            )
        } else if changes.count > 1 {
            let styledChanges: [StyledAssetChange] = changes.map { change in
                let decimalAmount = Decimal(string: change.amount, locale: .enUSPOSIX)
                let amount = if let decimalAmount {
                    CurrencyFormatter.localizedString(
                        from: decimalAmount,
                        format: .precision,
                        sign: .whenNotZero,
                        symbol: .custom(change.symbol)
                    )
                } else {
                    change.amount
                }
                let style: StyledAssetChange.AmountStyle
                if let decimalAmount, decimalAmount != 0 {
                    style = decimalAmount > 0 ? .incoming : .outgoing
                } else {
                    style = .primary
                }
                return StyledAssetChange(
                    token: change,
                    amount: amount,
                    amountStyle: style
                )
            }
            rows.append(.assetChanges(
                title: R.string.localizable.estimated_balance_change(),
                changes: styledChanges,
            ))
        }
        
        if rows.isEmpty {
            rows.append(
                .web3Amount(
                    caption: R.string.localizable.estimated_balance_change(),
                    content: .decodingFailed,
                    token: nil,
                    chain: nil
                )
            )
        }
        
        return rows
    }
    
    private func manipulateNavigationStack(in navigationController: UINavigationController) {
        switch proposer {
        case let .speedUp(sender), let .cancel(sender):
            if let viewController = navigationController.viewControllers.last,
               viewController as? Web3TransactionViewController == sender
            {
                navigationController.popViewController(animated: false)
            }
        default:
            navigationController.popToRootViewController(animated: false)
        }
    }
    
}
