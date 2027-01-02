import UIKit
import MixinClient

final class InvoicePreviewViewController: AuthenticationPreviewViewController {
    
    var manipulateNavigationStackOnFinished = true
    
    private let sender: UserItem
    
    private let operation: any InvoicePaymentOperation
    private let redirection: URL?
    
    init(
        sender: UserItem,
        issues: [PaymentPreconditionIssue],
        operation: any InvoicePaymentOperation,
        redirection: URL?
    ) {
        self.sender = sender
        self.operation = operation
        self.redirection = redirection
        super.init(session: operation.session, warnings: issues.map(\.description))
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let headerIconTokens: [MixinTokenItem] = operation.transactions.compactMap { transaction in
            if transaction.entry.isStorage {
                nil
            } else {
                transaction.token
            }
        }
        tableHeaderView.setIcon(tokens: headerIconTokens)
        tableHeaderView.titleLabel.text = R.string.localizable.batch_transfer_confirmation()
        tableHeaderView.subtitleTextView.text = R.string.localizable.signature_request_from(.mixin)
        
        let totalUSDAmount = operation.transactions.reduce(0) { result, item in
            result + item.token.decimalUSDPrice * item.entry.decimalAmount
        }
        let currency = session.client.fiatCurrency
        let totalFiatMoneyAmount = CurrencyFormatter.localizedString(
            from: totalUSDAmount * currency.decimalRate,
            format: .fiatMoneyPrecision,
            sign: .never,
            symbol: .currencySymbol(currency)
        )
        var rows: [Row] = [
            .info(caption: .totalAmount, content: totalFiatMoneyAmount, action: nil),
        ]
        
        let changes: [StyledAssetChange] = operation.transactions.compactMap { item in
            if item.entry.isStorage {
                return nil
            } else {
                let amount = CurrencyFormatter.localizedString(
                    from: -item.entry.decimalAmount,
                    format: .precision,
                    sign: .always,
                    symbol: .custom(item.token.symbol)
                )
                return StyledAssetChange(
                    token: item.token,
                    amount: amount,
                    amountStyle: .primary,
                )
            }
        }
        rows.append(.assetChanges(
            title: R.string.localizable.balance_changes(),
            changes: changes,
        ))
        
        let senderThreshold: Int32?
        switch operation.destination {
        case let .user(user):
            rows.append(.receivers([user], threshold: nil))
            senderThreshold = nil
        case let .multisig(threshold, users):
            rows.append(.receivers(users, threshold: threshold))
            senderThreshold = 1
        case let .mainnet(_, address):
            rows.append(.mainnetReceiver(address))
            senderThreshold = nil
        }
        rows.append(.senders([sender], multisigSigners: nil, threshold: senderThreshold))
        
        let storageTransactions = operation.transactions.filter(\.entry.isStorage)
        if let xin = storageTransactions.first?.token {
            let tokenAmount = storageTransactions.map(\.entry.decimalAmount).reduce(0, +)
            let fiatMoneyAmount = tokenAmount * xin.decimalUSDPrice * currency.decimalRate
            rows.append(.amount(
                caption: .networkFee,
                token: CurrencyFormatter.localizedString(
                    from: tokenAmount,
                    format: .precision,
                    sign: .never,
                    symbol: .custom(xin.symbol)
                ),
                fiatMoney: CurrencyFormatter.localizedString(
                    from: fiatMoneyAmount,
                    format: .fiatMoneyPrecision,
                    sign: .never,
                    symbol: .currencySymbol(currency)
                ),
                display: .byToken,
                boldPrimaryAmount: false
            ))
        } else {
            rows.append(.amount(
                caption: .networkFee,
                token: CurrencyFormatter.localizedString(
                    from: Decimal(0),
                    format: .precision,
                    sign: .never
                ),
                fiatMoney: CurrencyFormatter.localizedString(
                    from: Decimal(0),
                    format: .fiatMoneyPrecision,
                    sign: .never,
                    symbol: .currencySymbol(currency)
                ),
                display: .byToken,
                boldPrimaryAmount: false
            ))
        }
        
        if let memo = operation.memo,
           let value = memo.plainValue ?? memo.hexEncodedValue,
           !value.isEmpty
        {
            rows.append(.info(caption: .memo, content: value, action: nil))
        }
        
        reloadData(with: rows)
        EventReporting.report(event: .sendPreview)
    }
    
    override func performAction(with pin: String) {
        canDismissInteractively = false
        tableHeaderView.setIcon(progress: .busy)
        layoutTableHeaderView(title: R.string.localizable.sending_transfer_request(),
                              subtitle: R.string.localizable.transfer_sending_description())
        replaceTrayView(with: nil, animation: .vertical)
        Task {
            do {
                try await operation.start(pin: pin)
                UIDevice.current.playPaymentSuccess()
                canDismissInteractively = true
                tableHeaderView.setIcon(progress: .success)
                
                EventReporting.report(
                    event: .sendEnd,
                    tags: [
                        "wallet": "main",
                        "destination": "invoice"
                    ]
                )
                
                layoutTableHeaderView(title: R.string.localizable.transfer_success(),
                                      subtitle: R.string.localizable.transfer_sent_description())
                tableView.setContentOffset(.zero, animated: true)
                if redirection == nil {
                    loadFinishedTrayView()
                } else {
                    loadDialogTrayView(animation: .vertical) { view in
                        view.iconImageView.image = R.image.payment_merchant_success()?.withRenderingMode(.alwaysTemplate)
                        view.titleLabel.text = R.string.localizable.return_to_merchant_description()
                        view.leftButton.setTitle(R.string.localizable.back_to_merchant(), for: .normal)
                        view.leftButton.addTarget(self, action: #selector(gotoMerchant(_:)), for: .touchUpInside)
                        view.rightButton.setTitle(R.string.localizable.stay_in_mixin(), for: .normal)
                        view.rightButton.addTarget(self, action: #selector(close(_:)), for: .touchUpInside)
                        view.style = .gray
                    }
                }
                manipulateNavigationStackIfNeeded()
            } catch {
                let errorDescription = await PINVerificationFailureHandler.handle(error: error, client: session.client)
                canDismissInteractively = true
                tableHeaderView.setIcon(progress: .failure)
                layoutTableHeaderView(title: R.string.localizable.transfer_failed(),
                                      subtitle: errorDescription,
                                      style: .destructive)
                tableView.setContentOffset(.zero, animated: true)
                switch error {
                case HTTPClient.HTTPClientError.response(.malformedPin),
                     HTTPClient.HTTPClientError.response(.incorrectPIN),
                     TIPNode.Error.response(.incorrectPIN),
                     TIPNode.Error.response(.internalServer):
                    loadDoubleButtonTrayView(leftTitle: R.string.localizable.cancel(),
                                             leftAction: #selector(close(_:)),
                                             rightTitle: R.string.localizable.retry(),
                                             rightAction: #selector(confirm(_:)),
                                             animation: .vertical)
                default:
                    loadSingleButtonTrayView(title: R.string.localizable.got_it(),
                                             action: #selector(close(_:)))
                }
            }
        }
    }
    
    @objc private func gotoMerchant(_ sender: Any) {
        guard let redirection = redirection else {
            close(sender)
            return
        }
        presentingViewController?.dismiss(animated: true) {
            UIApplication.shared.open(redirection)
        }
    }
    
    private func manipulateNavigationStackIfNeeded() {
        guard manipulateNavigationStackOnFinished else {
            return
        }
        guard let navigation = UIApplication.shared.homeNavigationController else {
            return
        }
        switch operation.destination {
        case let .user(opponent):
            var viewControllers = navigation.viewControllers
            if viewControllers.lazy.compactMap({ $0 as? ConversationViewController }).first?.dataSource.ownerUser?.userId == opponent.userId {
                while (viewControllers.count > 0 && !(viewControllers.last is ConversationViewController)) {
                    viewControllers.removeLast()
                }
            } else {
                if opponent.isCreatedByMessenger {
                    while viewControllers.count > 1 {
                        viewControllers.removeLast()
                    }
                    let controller = ConversationViewController.instance(session: session, ownerUser: opponent)
                    viewControllers.append(controller)
                }
            }
            navigation.setViewControllers(viewControllers, animated: false)
        case .multisig, .mainnet:
            break
        }
    }
    
}
