import UIKit
import MixinClient

final class Web3TransactionViewController: TransactionViewController {
    
    override var viewOnExplorerURL: URL? {
        URL(string: "https://api.mixin.one/external/explore/\(transaction.chainID)/transactions/\(transaction.transactionHash)")
    }
    
    private let wallet: Web3Wallet
    private let availability: Web3Wallet.Availability
    
    private var transaction: Web3Transaction
    private var rows: [Row] = []
    
    private var speedUpOperation: Web3TransferOperation?
    private var cancelOperation: Web3TransferOperation?
    
    private var reviewPendingTransactionJobID: String?
    
    init(
        session: SignedInSession,
        wallet: Web3Wallet,
        transaction: Web3Transaction,
        availability: Web3Wallet.Availability,
    ) {
        self.wallet = wallet
        self.transaction = transaction
        self.availability = availability
        super.init(session: session)
        self.modalPresentationStyle = .custom
        self.transitioningDelegate = BackgroundDismissablePopupPresentationManager.shared
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.transaction()
        navigationItem.titleView = NavigationTitleView(
            title: R.string.localizable.transaction(),
            subtitle: wallet.name
        )
        tableView.register(R.nib.multipleAssetChangeCell)
        tableView.register(R.nib.authenticationPreviewInfoCell)
        tableView.dataSource = self
        tableView.delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadDataIfContains(_:)),
            name: Web3TransactionDAO.transactionDidUpdateNotification,
            object: nil
        )
        reloadData()
        if transaction.status == .pending {
            // This additional refresh repairs transaction records for some users whose failed gasless
            // transactions remain pending indefinitely due to a mismatch in `account` field.
            // It updates the status of these transactions without affecting normal ones.
            let hash = transaction.transactionHash
            let chainID = transaction.chainID
            let address = transaction.address
            Task { [session] in
                do {
                    let rawTx = try await session.web3Store.rawTransactions.pendingRawTransaction(hash: hash)
                    if let rawTx, rawTx.isGaslessSponsorTransaction {
                        session.client.logs.web3.info(category: "Web3TxView", message: "Skip additional refresh for gasless tx: \(hash)")
                        return
                    }
                    session.client.logs.web3.info(category: "Web3TxView", message: "Additional refresh for pending tx: \(hash)")
                    let tx = try await session.route.web3.transaction(chainID: chainID, hash: hash)
                    session.client.logs.web3.info(category: "Web3TxView", message: "Refreshed hash: \(tx.hash), state: \(tx.state.rawValue), cid: \(chainID)<->\(tx.chainID), address: \(address)<->\(tx.account)")
                    try await session.web3Store.transactions.setPendingTransactionStatus(
                        hash: hash,
                        chainID: chainID,
                        address: address,
                        state: tx.state.rawValue,
                    )
                } catch {
                    session.client.logs.web3.info(category: "Web3TxView", message: "Additional refresh failed: \(error)")
                }
            }
        }
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if transaction.status == .pending {
            let walletID = wallet.walletID
            let rawTask = ReviewPendingWeb3RawTransactionTask(walletID: walletID)
            let txTask = ReviewPendingWeb3TransactionTask(walletID: walletID)
            reviewPendingTransactionJobID = txTask.key
            session.managedTasks.submit(rawTask)
            // `submit` runs with a lower priority, it could be reordered after the cancellation
            Task { [session] in
                await session.client.managedTaskQueue.enqueue(txTask, in: session)
            }
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let id = reviewPendingTransactionJobID {
            Task { [session] in
                await session.client.managedTaskQueue.cancel(key: id)
            }
        }
    }
    
    @objc private func reloadDataIfContains(_ notification: Notification) {
        guard
            let userInfo = notification.userInfo,
            let transactions = userInfo[Web3TransactionDAO.UserInfoKey.transactions] as? [Web3Transaction]
        else {
            return
        }
        let newTransaction: Web3Transaction?
        if let sponsorTxID = userInfo[Web3TransactionDAO.UserInfoKey.sponsorTxID] as? String,
           self.transaction.transactionHash == sponsorTxID,
           transactions.count == 1
        {
            newTransaction = transactions.first
        } else {
            newTransaction = transactions.first(where: { $0.matches(with: transaction) })
        }
        if let newTransaction {
            self.transaction = newTransaction
            reloadData()
        }
    }
    
}

extension Web3TransactionViewController: PillActionView.Delegate {
    
    func pillActionView(_ view: PillActionView, didSelectActionAtIndex index: Int) {
        guard let action = Web3TransactionTableHeaderViewAction(rawValue: index) else {
            return
        }
        switch action {
        case .speedUp:
            guard let operation = speedUpOperation else {
                return
            }
            let preview = Web3TransferPreviewViewController(
                session: session,
                operation: operation,
                proposer: .speedUp(sender: self)
            )
            preview.manipulateNavigationStackOnFinished = true
            present(preview, animated: true)
        case .cancel:
            guard let operation = cancelOperation else {
                return
            }
            let preview = Web3TransferPreviewViewController(
                session: session,
                operation: operation,
                proposer: .cancel(sender: self)
            )
            preview.manipulateNavigationStackOnFinished = true
            present(preview, animated: true)
        }
        // Once operation is previewed, the fee will be loaded and never update again
        // Make new operations to keep the fee untouched
        reloadOverridingOperations()
    }
    
}

extension Web3TransactionViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch rows[indexPath.row] {
        case let .plain(key, value):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.snapshot_column, for: indexPath)!
            cell.titleLabel.text = key.localized.uppercased()
            cell.subtitleLabel.text = value
            cell.subtitleLabel.textColor = R.color.text()
            cell.disclosureIndicatorImageView.isHidden = true
            return cell
        case let .assetChanges(changes):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.multiple_asset_change, for: indexPath)!
            cell.contentLeadingConstraint.constant = 20
            cell.contentTrailingConstraint.constant = 20
            cell.titleLabel.text = R.string.localizable.balance_changes().uppercased()
            cell.reloadData(numberOfAssetChanges: changes.count) { index, row in
                let change = changes[index]
                if let token = change.token {
                    row.iconView.setIcon(token: token)
                }
                row.amountLabel.attributedText = change.amount
                row.networkLabel.text = nil
                row.leverageLabel?.removeFromSuperview()
            }
            cell.delegate = self
            return cell
        case let .fee(token, fiatMoney):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.auth_preview_info, for: indexPath)!
            cell.contentLeadingConstraint.constant = 20
            cell.contentTrailingConstraint.constant = 20
            cell.captionLabel.text = R.string.localizable.network_fee().uppercased()
            cell.primaryLabel.text = token
            cell.secondaryLabel.text = fiatMoney
            cell.setPrimaryLabel(usesBoldFont: false)
            cell.trailingContent = nil
            return cell
        case let .approval(token, amount):
            let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.multiple_asset_change, for: indexPath)!
            cell.contentLeadingConstraint.constant = 20
            cell.contentTrailingConstraint.constant = 20
            cell.titleLabel.text = R.string.localizable.preauthorize_amount().uppercased()
            cell.reloadData(numberOfAssetChanges: 1) { index, row in
                row.iconView.setIcon(token: token)
                let amountColor = switch transaction.status {
                case .success:
                    R.color.market_red()!
                default:
                    R.color.text()!
                }
                let amount = NSMutableAttributedString(
                    string: amount,
                    attributes: [
                        .font: UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 16, weight: .medium)),
                        .foregroundColor: amountColor,
                    ]
                )
                let attributedSymbol = NSAttributedString(
                    string: " " + token.symbol,
                    attributes: [
                        .font: UIFont.preferredFont(forTextStyle: .callout),
                        .foregroundColor: R.color.text_secondary()!,
                    ]
                )
                amount.append(attributedSymbol)
                row.amountLabel.attributedText = amount
                row.networkLabel.text = nil
            }
            cell.delegate = self
            return cell
        }
    }
    
}

extension Web3TransactionViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
    }
    
    func tableView(_ tableView: UITableView, shouldShowMenuForRowAt indexPath: IndexPath) -> Bool {
        rows[indexPath.row].allowsCopy
    }
    
    func tableView(_ tableView: UITableView, canPerformAction action: Selector, forRowAt indexPath: IndexPath, withSender sender: Any?) -> Bool {
        rows[indexPath.row].allowsCopy && action == #selector(copy(_:))
    }
    
    func tableView(_ tableView: UITableView, performAction action: Selector, forRowAt indexPath: IndexPath, withSender sender: Any?) {
        switch rows[indexPath.row] {
        case let .plain(_, value):
            UIPasteboard.general.string = value
            showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
        default:
            break
        }
    }
    
}

extension Web3TransactionViewController: MultipleAssetChangeCell.Delegate {
    
    func multipleAssetChangeCell(_ cell: MultipleAssetChangeCell, didSelectRowAt index: Int) {
        guard let indexPath = tableView.indexPath(for: cell) else {
            return
        }
        let assetID: String
        switch rows[indexPath.row] {
        case let .assetChanges(changes):
            guard changes.indices.contains(index), let token = changes[index].token else {
                return
            }
            assetID = token.assetID
        case let .approval(token, _):
            assetID = token.assetID
        default:
            return
        }
        viewToken(assetID: assetID)
    }
    
}

extension Web3TransactionViewController: SimpleWeb3TransactionTableHeaderView.Delegate {
    
    func simpleWeb3TransactionTableHeaderViewDidSelectToken(
        _ view: SimpleWeb3TransactionTableHeaderView,
    ) {
        guard let transfer = transaction.simpleTransfer else {
            return
        }
        viewToken(assetID: transfer.assetID)
    }
    
}

extension Web3TransactionViewController {
    
    private struct AssetChange {
        
        let token: Web3Token?
        let amount: NSAttributedString
        
        init(token: Web3Token?, amount: Decimal, color: UIColor) {
            let precision = token?.precision ?? 8
            let amount = NSMutableAttributedString(
                string: amount.formatted(
                    Decimal.FormatStyle.number
                        .locale(.current)
                        .grouping(.automatic)
                        .sign(strategy: .always(includingZero: false))
                        .precision(.fractionLength(0...Int(precision)))
                        .rounded(rule: .towardZero)
                ),
                attributes: [
                    .font: UIFont.preferredFont(forTextStyle: .callout),
                    .foregroundColor: color,
                ]
            )
            if let symbol = token?.symbol {
                let attributedSymbol = NSAttributedString(
                    string: " " + symbol,
                    attributes: [
                        .font: UIFont.preferredFont(forTextStyle: .callout),
                        .foregroundColor: R.color.text()!,
                    ]
                )
                amount.append(attributedSymbol)
            }
            
            self.token = token
            self.amount = amount
        }
        
    }
    
    private enum Row {
        
        case plain(key: Key, value: String)
        case assetChanges([AssetChange])
        case fee(token: String, fiatMoney: String)
        case approval(token: any Token, amount: String)
        
        var allowsCopy: Bool {
            switch self {
            case let .plain(key, _):
                key.allowsCopy
            default:
                false
            }
        }
        
    }
    
    private enum Key {
        
        case transactionHash
        case from
        case to
        case fee
        case type
        case network
        case date
        
        var localized: String {
            switch self {
            case .transactionHash:
                R.string.localizable.transaction_hash()
            case .from:
                R.string.localizable.from()
            case .to:
                R.string.localizable.to()
            case .fee:
                R.string.localizable.network_fee()
            case .type:
                R.string.localizable.type()
            case .network:
                R.string.localizable.network()
            case .date:
                R.string.localizable.date()
            }
        }
        
        var allowsCopy: Bool {
            switch self {
            case .transactionHash, .from, .to:
                true
            default:
                false
            }
        }
        
    }
    
    private func viewToken(assetID: String) {
        guard let navigationController else {
            return
        }
        var viewControllers = navigationController.viewControllers
        if let index = viewControllers.firstIndex(where: { $0 is Web3TokenViewController }),
           let tokenViewController = viewControllers[index] as? Web3TokenViewController
        {
            viewControllers.removeSubrange((index + 1)..<viewControllers.endIndex)
            if tokenViewController.token.assetID == assetID,
               tokenViewController.token.walletID == wallet.walletID
            {
                navigationController.setViewControllers(viewControllers, animated: true)
                return
            } else {
                viewControllers.removeLast()
            }
        }
        Task { @MainActor [weak self, session, wallet, availability] in
            if let token = try? await session.web3Store.tokens.token(walletID: wallet.walletID, assetID: assetID) {
                guard let self else {
                    return
                }
                let viewController = Web3TokenViewController(
                    session: session,
                    wallet: wallet,
                    token: token,
                    availability: availability,
                )
                viewControllers.append(viewController)
                navigationController.setViewControllers(viewControllers, animated: true)
            }
        }
    }
    
    private func reloadData() {
        Task { @MainActor [weak self, session, wallet, transaction] in
            let transferToken: Web3TokenItem?
            if let transfer = transaction.simpleTransfer {
                transferToken = try? await session.web3Store.tokens.token(walletID: wallet.walletID, assetID: transfer.assetID)
            } else {
                transferToken = nil
            }
            let nativeFeeToken = try? await session.web3Store.tokens.token(walletID: wallet.walletID, assetID: transaction.chainID)
            let rawTransaction: Web3RawTransaction?
            if transaction.status == .pending {
                rawTransaction = try? await session.web3Store.rawTransactions.pendingRawTransaction(hash: transaction.transactionHash)
            } else {
                rawTransaction = nil
            }
            let feeToken: Web3TokenItem?
            if let feeAssetID = transaction.sponsorFeeAssetID, !feeAssetID.isEmpty {
                feeToken = try? await session.web3Store.tokens.token(walletID: wallet.walletID, assetID: feeAssetID)
            } else {
                feeToken = nil
            }
            let tokens: [String: Web3TokenItem]
            if transaction.simpleTransfer == nil {
                tokens = ((try? await session.web3Store.tokens.tokenItems(
                    walletID: wallet.walletID,
                    ids: Array(transaction.allAssetIDs),
                )) ?? []).reduce(into: [:]) { result, token in
                    result[token.assetID] = token
                }
            } else {
                tokens = [:]
            }
            let approvalToken: Web3TokenItem?
            if let approval = transaction.approvals?.first {
                approvalToken = try? await session.web3Store.tokens.token(walletID: wallet.walletID, assetID: approval.assetID)
            } else {
                approvalToken = nil
            }
            guard let self, self.transaction.transactionHash == transaction.transactionHash else {
                return
            }
            self.applyReloadData(
                transaction: transaction,
                transferToken: transferToken,
                nativeFeeToken: nativeFeeToken,
                rawTransaction: rawTransaction,
                sponsorFeeToken: feeToken,
                tokens: tokens,
                approvalToken: approvalToken,
            )
        }
    }
    
    private func applyReloadData(
        transaction: Web3Transaction,
        transferToken: Web3TokenItem?,
        nativeFeeToken: Web3TokenItem?,
        rawTransaction: Web3RawTransaction?,
        sponsorFeeToken: Web3TokenItem?,
        tokens: [String: Web3TokenItem],
        approvalToken: Web3TokenItem?,
    ) {
        if let transfer = transaction.simpleTransfer {
            let simpleHeaderView = tableView.tableHeaderView as? SimpleWeb3TransactionTableHeaderView
            ?? R.nib.simpleWeb3TransactionTableHeaderView(withOwner: nil)!
            simpleHeaderView.delegate = self
            if let token = transferToken {
                simpleHeaderView.iconView.setIcon(web3Token: token)
                simpleHeaderView.symbolLabel.text = token.symbol
                simpleHeaderView.nowValueLabel.text = R.string.localizable.value_now(
                    token.decimalUSDPrice > 0
                    ? fiatMoneyValue(amount: abs(transfer.directionalAmount), usdPrice: token.decimalUSDPrice)
                    : R.string.localizable.na()
                )
                simpleHeaderView.thenValueLabel.text = " "
                Task { @MainActor [weak self, session] in
                    guard let price = try? await session.client.http.historicalUSDPrice(
                        assetID: token.assetID,
                        offset: transaction.createdAt,
                    ), let self else {
                        return
                    }
                    let thenValue = price > 0
                        ? self.fiatMoneyValue(amount: abs(transfer.directionalAmount), usdPrice: price)
                        : R.string.localizable.na()
                    simpleHeaderView.thenValueLabel.text = R.string.localizable.value_then(thenValue)
                }
            } else {
                simpleHeaderView.symbolLabel.text = nil
                simpleHeaderView.nowValueLabel.isHidden = true
                simpleHeaderView.thenValueLabel.isHidden = true
            }
            simpleHeaderView.amountLabel.textColor = if transfer.directionalAmount == 0 {
                Web3Transaction.Color.unavailable
            } else if transfer.directionalAmount > 0 {
                transaction.amountColors().receive
            } else {
                transaction.amountColors().send
            }
            simpleHeaderView.amountLabel.text = transfer.localizedAmountString
            simpleHeaderView.statusLabel.load(status: transaction.status)
            tableView.tableHeaderView = simpleHeaderView
        } else {
            let complexHeaderView = tableView.tableHeaderView as? ComplexWeb3TransactionTableHeaderView
            ?? R.nib.complexWeb3TransactionTableHeaderView(withOwner: nil)!
            switch transaction.transactionType.knownCase {
            case .transferIn:
                complexHeaderView.iconView.image = R.image.transaction_type_transfer_in()
            case .transferOut:
                complexHeaderView.iconView.image = R.image.transaction_type_transfer_out()
            case .none, .unknown:
                complexHeaderView.iconView.image = R.image.transaction_type_unknown()
            case .swap:
                complexHeaderView.iconView.image = R.image.transaction_type_swap()
            case .approval:
                complexHeaderView.iconView.image = R.image.transaction_type_approval()
            }
            complexHeaderView.titleLabel.text = transaction.transactionType.localized
            complexHeaderView.statusLabel.load(status: transaction.status)
            tableView.tableHeaderView = complexHeaderView
        }
        if let headerView = tableView.tableHeaderView as? Web3TransactionTableHeaderView {
            if transaction.isMalicious {
                headerView.showMaliciousWarningView()
            } else {
                headerView.hideMaliciousWarningView()
            }
        }
        layoutTableHeaderView()
        
        let currency = session.client.fiatCurrency
        
        let feeRow: Row?
        switch transaction.transactionType.knownCase {
        case .transferIn:
            feeRow = nil
        default:
            let isPendingGaslessTransaction: Bool
            if transaction.status == .pending,
               let rawTransaction,
               rawTransaction.isGaslessSponsorTransaction || rawTransaction.isGaslessBroadcastTransaction
            {
                isPendingGaslessTransaction = true
            } else {
                isPendingGaslessTransaction = false
            }
            if let feeAssetID = transaction.sponsorFeeAssetID,
               !feeAssetID.isEmpty,
               let feeAmount = transaction.sponsorFeeAmount,
               !feeAmount.isEmpty
            {
                if let feeToken = sponsorFeeToken,
                   let decimalFeeAmount = Decimal(string: feeAmount, locale: .enUSPOSIX)
                {
                    feeRow = .fee(
                        token: CurrencyFormatter.localizedString(
                            from: decimalFeeAmount,
                            format: .precision,
                            sign: .never,
                            symbol: .custom(feeToken.symbol)
                        ),
                        fiatMoney: CurrencyFormatter.localizedString(
                            from: decimalFeeAmount * feeToken.decimalUSDPrice * currency.decimalRate,
                            format: .precision,
                            sign: .never,
                            symbol: .currencySymbol(currency)
                        )
                    )
                } else {
                    feeRow = .plain(key: .fee, value: feeAmount)
                }
            } else if isPendingGaslessTransaction {
                feeRow = nil
            } else if let nativeFeeToken, let amount = Decimal(string: transaction.fee, locale: .enUSPOSIX) {
                feeRow = .fee(
                    token: CurrencyFormatter.localizedString(
                        from: amount,
                        format: .precision,
                        sign: .never,
                        symbol: .custom(nativeFeeToken.symbol)
                    ),
                    fiatMoney: CurrencyFormatter.localizedString(
                        from: amount * nativeFeeToken.decimalUSDPrice * currency.decimalRate,
                        format: .precision,
                        sign: .never,
                        symbol: .currencySymbol(currency)
                    )
                )
            } else {
                feeRow = .plain(key: .fee, value: transaction.fee)
            }
        }
        
        if let transfer = transaction.simpleTransfer {
            rows = [
                .plain(key: .transactionHash, value: transaction.transactionHash),
            ]
            if let fromAddress = transfer.fromAddress {
                rows.append(.plain(key: .from, value: fromAddress))
            } else if let toAddress = transfer.toAddress {
                rows.append(.plain(key: .to, value: toAddress))
            }
            if let feeRow {
                rows.append(feeRow)
            }
        } else {
            switch transaction.transactionType.knownCase {
            case .transferIn, .transferOut, .swap, .none, .unknown:
                let (sendColor, receiveColor) = transaction.amountColors()
                let changes = transaction.assetChanges.map { change in
                    AssetChange(
                        token: tokens[change.assetID],
                        amount: change.amount,
                        color: change.amount >= 0 ? receiveColor : sendColor,
                    )
                }
                if changes.isEmpty {
                    rows = []
                } else {
                    rows = [.assetChanges(changes)]
                }
                rows.append(.plain(key: .transactionHash, value: transaction.transactionHash))
                if let feeRow {
                    rows.append(feeRow)
                }
            case .approval:
                if let approval = transaction.approvals?.first,
                   let token = approvalToken
                {
                    let localizedAmount = switch approval.approvalType {
                    case .known(.unlimited):
                        R.string.localizable.approval_unlimited()
                    case .known(.other):
                        approval.localizedAmount
                    case .unknown(let value):
                        value
                    }
                    rows = [.approval(token: token, amount: localizedAmount)]
                } else {
                    rows = []
                }
                rows.append(.plain(key: .transactionHash, value: transaction.transactionHash))
                if let toAddress = transaction.receivers?.first?.to {
                    rows.append(.plain(key: .to, value: toAddress))
                }
            }
        }
        
        rows.append(.plain(key: .type, value: transaction.transactionType.localized))
        
        if let network = nativeFeeToken?.depositNetworkName {
            rows.append(.plain(key: .network, value: network))
        }
        
        let transactionAt: String = if let date = transaction.transactionAtDate {
            DateFormatter.dateFull.string(from: date)
        } else {
            transaction.transactionAt
        }
        rows.append(.plain(key: .date, value: transactionAt))
        
        tableView.reloadData()
        reloadOverridingOperations()
    }
    
    private func reloadOverridingOperations() {
        guard
            transaction.status == .pending,
            let chain = Web3Chain.chain(chainID: transaction.chainID)
        else {
            reloadHeaderView(speedUpOperation: nil, cancelOperation: nil)
            return
        }
        let hash = transaction.transactionHash
        switch chain.kind {
        case .solana:
            break
        case .bitcoin:
            Task { @MainActor [session, wallet, weak self] in
                let speedUpOperation: Web3TransferOperation?
                let cancelOperation: Web3TransferOperation?
                if let fromAddress = try? await session.web3Store.addresses.address(walletID: wallet.walletID, chainID: chain.chainID),
                   let rawTransaction = try? await session.web3Store.rawTransactions.pendingRawTransaction(hash: hash)
                {
                    do {
                        speedUpOperation = try await BitcoinSpeedUpOperation(
                            signedInSession: session,
                            wallet: wallet,
                            fromAddress: fromAddress,
                            transaction: rawTransaction,
                        )
                    } catch {
                        session.client.logs.general.debug(category: "Web3Txn", message: "Speed up failed: \(error)")
                        speedUpOperation = nil
                    }
                    do {
                        cancelOperation = try await BitcoinCancelOperation(
                            signedInSession: session,
                            wallet: wallet,
                            fromAddress: fromAddress,
                            transaction: rawTransaction,
                        )
                    } catch {
                        session.client.logs.general.debug(category: "Web3Txn", message: "Cancel failed: \(error)")
                        cancelOperation = nil
                    }
                } else {
                    speedUpOperation = nil
                    cancelOperation = nil
                }
                self?.reloadHeaderView(
                    speedUpOperation: speedUpOperation,
                    cancelOperation: cancelOperation
                )
            }
        case .pearl:
            Task { @MainActor [session, wallet, weak self] in
                let speedUpOperation: Web3TransferOperation?
                let cancelOperation: Web3TransferOperation?
                if let fromAddress = try? await session.web3Store.addresses.address(walletID: wallet.walletID, chainID: chain.chainID),
                   let rawTransaction = try? await session.web3Store.rawTransactions.pendingRawTransaction(hash: hash)
                {
                    do {
                        speedUpOperation = try await PearlSpeedUpOperation(
                            signedInSession: session,
                            wallet: wallet,
                            fromAddress: fromAddress,
                            transaction: rawTransaction,
                        )
                    } catch {
                        session.client.logs.general.debug(category: "Web3Txn", message: "Speed up failed: \(error)")
                        speedUpOperation = nil
                    }
                    do {
                        cancelOperation = try await PearlCancelOperation(
                            signedInSession: session,
                            wallet: wallet,
                            fromAddress: fromAddress,
                            transaction: rawTransaction,
                        )
                    } catch {
                        session.client.logs.general.debug(category: "Web3Txn", message: "Cancel failed: \(error)")
                        cancelOperation = nil
                    }
                } else {
                    speedUpOperation = nil
                    cancelOperation = nil
                }
                self?.reloadHeaderView(
                    speedUpOperation: speedUpOperation,
                    cancelOperation: cancelOperation
                )
            }
        case .evm:
            Task { @MainActor [session, wallet, weak self] in
                var speedUpOperation: Web3TransferOperation?
                var cancelOperation: Web3TransferOperation?
                if let fromAddress = try? await session.web3Store.addresses.address(walletID: wallet.walletID, chainID: chain.chainID),
                   let rawTransaction = try? await session.web3Store.rawTransactions.pendingRawTransaction(hash: hash),
                   !rawTransaction.isGaslessSponsorTransaction,
                   !rawTransaction.isGaslessBroadcastTransaction
                {
                    do {
                        let transaction = try EVM.Transaction(rawTransaction: rawTransaction.raw)
                        do {
                            speedUpOperation = try await EVMSpeedUpOperation(
                                signedInSession: session,
                                wallet: wallet,
                                fromAddress: fromAddress,
                                transaction: transaction,
                                chain: chain,
                            )
                        } catch {
                            session.client.logs.general.debug(category: "Web3Txn", message: "Speed up failed: \(error)")
                        }
                        do {
                            cancelOperation = try await EVMCancelOperation(
                                signedInSession: session,
                                wallet: wallet,
                                fromAddress: fromAddress,
                                transaction: transaction,
                                chain: chain,
                            )
                        } catch {
                            session.client.logs.general.debug(category: "Web3Txn", message: "Cancel failed: \(error)")
                        }
                    } catch {
                        session.client.logs.general.debug(category: "Web3Txn", message: "Decode EVM transaction failed: \(error)")
                    }
                }
                self?.reloadHeaderView(
                    speedUpOperation: speedUpOperation,
                    cancelOperation: cancelOperation
                )
            }
        }
    }
    
    private func reloadHeaderView(
        speedUpOperation: Web3TransferOperation?,
        cancelOperation: Web3TransferOperation?
    ) {
        self.speedUpOperation = speedUpOperation
        self.cancelOperation = cancelOperation
        guard let headerView = self.tableView.tableHeaderView as? Web3TransactionTableHeaderView else {
            return
        }
        var actions: [Web3TransactionTableHeaderViewAction] = []
        if speedUpOperation != nil {
            actions.append(.speedUp)
        }
        if cancelOperation != nil {
            actions.append(.cancel)
        }
        if actions.isEmpty {
            headerView.hideActionView()
        } else {
            headerView.showActionView(actions: actions)
            headerView.actionView?.delegate = self
        }
        self.layoutTableHeaderView()
        self.tableView.tableHeaderView = headerView
    }
    
}
