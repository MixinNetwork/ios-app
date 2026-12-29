import UIKit
import Combine
import MixinServices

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
    private var loadTask: Task<Void, Never>?
    private var balanceChangeRange: Range<Int>?
    private var feeIndex: Int?
    
    init(operation: Web3TransferOperation, proposer: Proposer?) {
        self.operation = operation
        self.proposer = proposer
        super.init(wallet: .common(operation.wallet), warnings: [])
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    deinit {
        loadTask?.cancel()
        Logger.web3.info(category: "Web3TransferView", message: "\(self) deinited")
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
        
        let balanceChangeRange: Range<Int>?
        let feeIndex: Int?
        if operationContainsSetAuthority {
            balanceChangeRange = nil
            feeIndex = nil
        } else {
            switch operation.simulationDisplay {
            case .byLocal(let simulation):
                rows = makeRows(simulation: simulation)
                balanceChangeRange = nil
                feeIndex = rows.count
            case .byRemoteWithLocalFallback(let localSimulation):
                rows = makeRows(simulation: localSimulation)
                balanceChangeRange = 0..<rows.count
                feeIndex = rows.count
            case .byRemote:
                rows.append(
                    .web3Message(
                        caption: R.string.localizable.estimated_balance_change(),
                        message: R.string.localizable.loading()
                    )
                )
                balanceChangeRange = 0..<1
                feeIndex = 1
            case .hidden:
                balanceChangeRange = nil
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
        
        self.balanceChangeRange = balanceChangeRange
        self.feeIndex = feeIndex
        
        stateObserver = operation.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.reloadData(state: state)
            }
        reloadData(state: operation.state)
        loadOperationDetails()
        reporter.report(event: .sendPreview)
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
            let preview = TextPreviewViewController(text: .plain(message))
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
    
    @objc private func retryPreparation(_ sender: Any) {
        tableHeaderView.setIcon { imageView in
            imageView.image = R.image.web3_sign_transfer()
        }
        layoutTableHeaderView(
            title: R.string.localizable.web3_transaction_request(),
            subtitle: R.string.localizable.signature_request_from(.mixin),
            style: [],
        )
        loadInitialTrayView(animated: true)
        operation.resetForRetryPreparation()
        reloadData(state: operation.state)
        loadOperationDetails()
    }
    
    private func loadOperationDetails() {
        loadTask?.cancel()
        loadTask = Task {
            if let index = self.feeIndex {
                do {
                    try await self.loadFee(replacingRowAt: index)
                } catch {
                    Logger.web3.error(category: "Web3TransferView", message: "Load fee: \(error)")
                }
            }
            guard !Task.isCancelled else {
                return
            }
            if let range = self.balanceChangeRange {
                switch operation.simulationDisplay {
                case .byRemote:
                    await self.loadBalanceChange(replacingRowAt: range.lowerBound)
                case .byRemoteWithLocalFallback(let localSimulation):
                    await self.loadBalanceChangeWithFallback(
                        replacingRowsIn: range,
                        localSimulation: localSimulation,
                    )
                case .byLocal, .hidden:
                    break
                }
            }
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
            let unavailableTitle = switch proposer {
            case .speedUp:
                R.string.localizable.speed_up_failed()
            case .cancel:
                R.string.localizable.cancel_transaction()
            case .dapp, .user, .none:
                R.string.localizable.web3_transaction_request()
            }
            CATransaction.performWithoutAnimation {
                tableHeaderView.setIcon(progress: .failure)
                layoutTableHeaderView(
                    title: unavailableTitle,
                    subtitle: reason,
                    style: .destructive,
                )
            }
            tableView.setContentOffset(.zero, animated: true)
            if operation.isRetryPreparingAvailable {
                loadDoubleButtonTrayView(
                    leftTitle: R.string.localizable.cancel(),
                    leftAction: #selector(close(_:)),
                    rightTitle: R.string.localizable.retry(),
                    rightAction: #selector(retryPreparation(_:)),
                    animation: .vertical,
                )
            } else {
                loadSingleButtonTrayView(
                    title: R.string.localizable.done(),
                    action: #selector(close(_:))
                )
            }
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
                if let error = error as? MixinAPIError,
                   PINVerificationFailureHandler.canHandle(error: error)
                {
                    errorDescription = await PINVerificationFailureHandler.handle(error: error)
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
            loadDoubleButtonTrayView(leftTitle: R.string.localizable.cancel(),
                                     leftAction: #selector(close(_:)),
                                     rightTitle: R.string.localizable.retry(),
                                     rightAction: #selector(resendTransaction(_:)),
                                     animation: .vertical)
        case .success:
            reporter.report(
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
        let feeCost = if fee.fiatMoneyAmount >= 0.01 {
            CurrencyFormatter.localizedString(
                from: fee.fiatMoneyAmount,
                format: .fiatMoneyPrecision,
                sign: .never,
                symbol: .currencySymbol
            )
        } else {
            "<" + CurrencyFormatter.localizedString(
                from: 0.01,
                format: .fiatMoneyPrecision,
                sign: .never,
                symbol: .currencySymbol
            )
        }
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
        let simulationRows: [Row]
        do {
            let simulation = try await operation.simulateTransaction()
            simulationRows = makeRows(simulation: simulation)
        } catch {
            simulationRows = makeRows(simulation: .empty)
        }
        await MainActor.run {
            if let row = simulationRows.first {
                self.replaceRow(at: index, with: row)
            }
            if simulationRows.count > 1 {
                for i in 1..<simulationRows.count {
                    self.insertRow(simulationRows[i], at: index + i)
                }
            }
        }
    }
    
    private func loadBalanceChangeWithFallback(
        replacingRowsIn range: Range<Int>,
        localSimulation: TransactionSimulation,
    ) async {
        let simulation: TransactionSimulation
        do {
            simulation = try await operation.simulateTransaction()
        } catch {
            return
        }
        let hasChanges = !(simulation.balanceChanges?.isEmpty ?? true)
            || !(simulation.approves?.isEmpty ?? true)
        let resolvedSimulation = hasChanges ? simulation : localSimulation
        let simulationRows = makeRows(simulation: resolvedSimulation)
        await MainActor.run {
            guard !Task.isCancelled else {
                return
            }
            switch self.operation.state {
            case .loading, .ready:
                break
            default:
                return
            }
            let sharedCount = min(range.count, simulationRows.count)
            for offset in 0..<sharedCount {
                self.replaceRow(at: range.lowerBound + offset, with: simulationRows[offset])
            }
            if simulationRows.count > range.count {
                let insertedCount = simulationRows.count - range.count
                for offset in range.count..<simulationRows.count {
                    self.insertRow(simulationRows[offset], at: range.lowerBound + offset)
                }
                self.balanceChangeRange = range.lowerBound..<(range.lowerBound + simulationRows.count)
                if let feeIndex = self.feeIndex {
                    self.feeIndex = feeIndex + insertedCount
                }
            }
        }
    }
    
    private func makeRows(simulation: TransactionSimulation) -> [Row] {
        var rows: [Row] = []
        
        for approve in simulation.approves ?? [] {
            let token = Web3TokenDAO.shared.token(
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
                        from: value * token.decimalUSDPrice * Currency.current.decimalRate,
                        format: .fiatMoneyPrecision,
                        sign: .never,
                        symbol: .currencySymbol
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
            let token = Web3TokenDAO.shared.token(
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
                    from: abs(decimalAmount) * token.decimalUSDPrice * Currency.current.decimalRate,
                    format: .fiatMoneyPrecision,
                    sign: .never,
                    symbol: .currencySymbol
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
