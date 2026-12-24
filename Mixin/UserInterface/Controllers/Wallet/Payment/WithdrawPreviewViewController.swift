import UIKit
import MixinClient

final class WithdrawPreviewViewController: WalletIdentifyingAuthenticationPreviewViewController {
    
    var manipulateNavigationStackOnFinished = true
    
    private let operation: WithdrawPaymentOperation
    private let amountDisplay: AmountIntent
    
    init(
        issues: [PaymentPreconditionIssue],
        operation: WithdrawPaymentOperation,
        amountDisplay: AmountIntent,
    ) {
        self.operation = operation
        self.amountDisplay = amountDisplay
        super.init(session: operation.session, wallet: .privacy, warnings: issues.map(\.description))
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let withdrawalToken = operation.withdrawalToken
        let withdrawalTokenAmount = operation.withdrawalTokenAmount
        let withdrawalFiatMoneyAmount = operation.withdrawalFiatMoneyAmount
        let feeToken = operation.feeToken
        let feeTokenAmount = operation.feeAmount
        
        tableHeaderView.setIcon(token: withdrawalToken)
        tableHeaderView.titleLabel.text = R.string.localizable.confirm_withdrawal()
        tableHeaderView.subtitleTextView.text = R.string.localizable.review_withdrawal_hint()
        
        let currency = session.client.fiatCurrency
        let feeFiatMoneyAmount = feeTokenAmount * feeToken.decimalUSDPrice * currency.decimalRate
        let totalFiatMoneyAmount = withdrawalFiatMoneyAmount + feeFiatMoneyAmount
        
        let withdrawalTokenValue = CurrencyFormatter.localizedString(from: withdrawalTokenAmount, format: .precision, sign: .never, symbol: .custom(withdrawalToken.symbol))
        let withdrawalFiatMoneyValue = CurrencyFormatter.localizedString(
            from: operation.withdrawalFiatMoneyAmount,
            format: .fiatMoneyPrecision,
            sign: .never,
            symbol: .currencySymbol(currency),
        )
        let feeTokenValue = CurrencyFormatter.localizedString(from: feeTokenAmount, format: .precision, sign: .never, symbol: .custom(feeToken.symbol))
        let feeFiatMoneyValue = CurrencyFormatter.localizedString(
            from: feeFiatMoneyAmount,
            format: .fiatMoneyPrecision,
            sign: .never,
            symbol: .currencySymbol(currency),
        )
        let totalFiatMoneyValue = CurrencyFormatter.localizedString(
            from: totalFiatMoneyAmount,
            format: .fiatMoneyPrecision,
            sign: .never,
            symbol: .currencySymbol(currency),
        )
        
        var rows: [Row] = [
            .amount(caption: .amount, token: withdrawalTokenValue, fiatMoney: withdrawalFiatMoneyValue, display: amountDisplay, boldPrimaryAmount: true),
        ]
        switch operation.addressLabel {
        case .wallet(.safe(let wallet)):
            rows.append(.wallet(
                caption: .receiver,
                wallet: .safe(wallet),
                threshold: nil
            ))
        case .addressBook, .wallet, .walletWithoutSecret, .contact, .none:
            rows.append(.address(
                caption: .receiver,
                address: operation.address.fullRepresentation,
                label: operation.addressLabel
            ))
        }
        rows.append(.wallet(caption: .sender, wallet: .privacy, threshold: nil))
        let isFeeWaived = operation.addressLabel?.isFeeWaived() ?? false
        let feeRow: Row = if isFeeWaived {
            .waivedFee(
                token: feeTokenValue,
                fiatMoney: feeFiatMoneyValue,
                display: amountDisplay
            )
        } else {
            .amount(
                caption: .fee,
                token: feeTokenValue,
                fiatMoney: feeFiatMoneyValue,
                display: amountDisplay,
                boldPrimaryAmount: false
            )
        }
        rows.append(feeRow)
        if operation.isFeeTokenDifferent {
            let totalTokenValue = "\(withdrawalTokenValue) + \(feeTokenValue)"
            rows.append(.amount(caption: .total, token: totalTokenValue, fiatMoney: totalFiatMoneyValue, display: amountDisplay, boldPrimaryAmount: false))
        } else {
            let totalTokenAmount = withdrawalTokenAmount + feeTokenAmount
            let totalTokenValue = CurrencyFormatter.localizedString(from: totalTokenAmount, format: .precision, sign: .never, symbol: .custom(withdrawalToken.symbol))
            rows.append(.amount(caption: .total, token: totalTokenValue, fiatMoney: totalFiatMoneyValue, display: amountDisplay, boldPrimaryAmount: false))
        }
        rows.append(.info(caption: .network, content: withdrawalToken.depositNetworkName ?? "", action: nil))
        reloadData(with: rows)
        EventReporting.report(event: .sendPreview)
    }
    
    override func tableView(_ tableView: UITableView, didSelectRow row: Row) {
        switch row {
        case .waivedFee:
            let description = CrossWalletTransactionFreeIntroductionViewController()
            present(description, animated: true)
        default:
            break
        }
    }
    
    override func performAction(with pin: String) {
        canDismissInteractively = false
        tableHeaderView.setIcon(progress: .busy)
        layoutTableHeaderView(title: R.string.localizable.sending_withdrawal_request(),
                              subtitle: R.string.localizable.withdrawal_sending_description())
        replaceTrayView(with: nil, animation: .vertical)
        Task {
            do {
                try await operation.start(pin: pin)
                EventReporting.report(
                    event: .sendEnd,
                    tags: [
                        "wallet": "main",
                        "destination": "withdrawal",
                        "asset_symbol": operation.withdrawalToken.symbol,
                        "asset_level": EventReporting.assetLevel(decimalUSDPrice: operation.withdrawalToken.decimalUSDPrice, decimalAmount: operation.withdrawalTokenAmount)
                    ]
                )
                
                canDismissInteractively = true
                tableHeaderView.setIcon(progress: .success)
                layoutTableHeaderView(title: R.string.localizable.withdrawal_request_sent(),
                                      subtitle: R.string.localizable.withdrawal_sent_description())
                tableView.setContentOffset(.zero, animated: true)
                loadFinishedTrayView()
                manipulateNavigationStackIfNeeded()
            } catch {
                let errorDescription = await PINVerificationFailureHandler.handle(error: error, client: session.client)
                canDismissInteractively = true
                tableHeaderView.setIcon(progress: .failure)
                layoutTableHeaderView(title: R.string.localizable.withdrawal_failed(),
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
    
    private func manipulateNavigationStackIfNeeded() {
        guard manipulateNavigationStackOnFinished else {
            return
        }
        guard let navigation = UIApplication.shared.homeNavigationController else {
            return
        }
        var viewControllers = navigation.viewControllers
        while viewControllers.count > 1 {
            if viewControllers.last is MixinTokenViewController {
                break
            }
            viewControllers.removeLast()
        }
        navigation.setViewControllers(viewControllers, animated: false)
    }
    
}
