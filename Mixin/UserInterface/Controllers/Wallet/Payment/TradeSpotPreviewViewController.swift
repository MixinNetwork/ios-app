import UIKit
import MixinClient

final class TradeSpotPreviewViewController: WalletIdentifyingAuthenticationPreviewViewController {
    
    enum Operation {
        case mixin(TransferPaymentOperation)
        case web3(Web3TransferOperation)
    }
    
    private let mode: Payment.TradeContext.Mode
    private let operation: Operation
    
    private let sendToken: any ValuableToken
    private let sendAmount: Decimal
    
    private let receiveToken: any Token
    private let receiveAmount: Decimal
    
    private let receiver: UserItem
    
    init(
        session: SignedInSession,
        wallet: Wallet, mode: Payment.TradeContext.Mode,
        operation: Operation,
        sendToken: any ValuableToken, sendAmount: Decimal,
        receiveToken: any Token, receiveAmount: Decimal,
        receiver: UserItem, warnings: [String]
    ) {
        self.mode = mode
        self.operation = operation
        self.sendToken = sendToken
        self.sendAmount = sendAmount
        self.receiveToken = receiveToken
        self.receiveAmount = receiveAmount
        self.receiver = receiver
        super.init(session: session, wallet: wallet, warnings: warnings)
    }
    
    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        tableHeaderView.setIcon(sendToken: sendToken, receiveToken: receiveToken)
        tableHeaderView.subtitleTextView.text = R.string.localizable.signature_request_from(.mixin)
        let orderType: String
        switch mode {
        case .simple:
            orderType = R.string.localizable.order_type_swap()
            tableHeaderView.titleLabel.text = R.string.localizable.swap_confirmation()
        case .advanced:
            orderType = R.string.localizable.order_type_limit()
            tableHeaderView.titleLabel.text = R.string.localizable.limit_order_confirmation()
        }
        
        var rows: [Row]
        rows = [
            .assetChanges(
                title: R.string.localizable.estimated_balance_change(),
                changes: [
                    StyledAssetChange(
                        token: sendToken,
                        amount: CurrencyFormatter.localizedString(
                            from: -sendAmount,
                            format: .precision,
                            sign: .always,
                            symbol: .custom(sendToken.symbol)
                        ),
                        amountStyle: .outgoing
                    ),
                    StyledAssetChange(
                        token: receiveToken,
                        amount: CurrencyFormatter.localizedString(
                            from: receiveAmount,
                            format: .precision,
                            sign: .always,
                            symbol: .custom(receiveToken.symbol)
                        ),
                        amountStyle: .incoming
                    ),
                ]
            ),
            .info(
                caption: .string(R.string.localizable.order_type()),
                content: orderType,
                action: nil,
            ),
            .doubleLineInfo(
                caption: .price,
                primary: ExchangeRateQuote.expression(
                    sendAmount: sendAmount,
                    sendSymbol: sendToken.symbol,
                    receiveAmount: receiveAmount,
                    receiveSymbol: receiveToken.symbol,
                    numeraire: .receive
                ),
                secondary: .plain(
                    ExchangeRateQuote.expression(
                        sendAmount: sendAmount,
                        sendSymbol: sendToken.symbol,
                        receiveAmount: receiveAmount,
                        receiveSymbol: receiveToken.symbol,
                        numeraire: .send
                    )
                ),
                infoAction: nil,
            ),
        ]
        
        switch mode {
        case .simple:
            break
        case .advanced(let expiry):
            rows.append(
                .info(
                    caption: .string(R.string.localizable.trade_expiry()),
                    content: expiry.localizedName,
                    action: nil,
                )
            )
        }
        
        let currency = session.client.fiatCurrency
        switch operation {
        case .mixin(let operation):
            let feeTokenValue = CurrencyFormatter.localizedString(from: Decimal(0), format: .precision, sign: .never)
            let feeFiatMoneyValue = CurrencyFormatter.localizedString(
                from: Decimal(0),
                format: .fiatMoneyPrecision,
                sign: .never,
                symbol: .currencySymbol(currency),
            )
            rows.append(.amount(caption: .networkFee, token: feeTokenValue, fiatMoney: feeFiatMoneyValue, display: .byToken, boldPrimaryAmount: false))
            rows.append(.receivers([receiver], threshold: nil))
            rows.append(.wallet(caption: .sender, wallet: .privacy, threshold: nil))
            if let memo = operation.extra.plainValue, !memo.isEmpty {
                rows.append(.info(caption: .memo, content: memo, action: nil))
            }
        case .web3(let operation):
            if let fee = operation.fee?.selected {
                if fee is Web3GaslessTradingFee {
                    let feeValue = Decimal(0).formatted()
                    let feeCost = Decimal(0).formatted(
                        Decimal.FormatStyle.Currency(
                            code: currency.code
                        )
                        .presentation(.narrow)
                        .precision(.fractionLength(0...0))
                    )
                    rows.append(.amount(
                        caption: .fee,
                        token: feeValue,
                        fiatMoney: feeCost,
                        display: .byToken,
                        boldPrimaryAmount: false
                    ))
                } else {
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
                    let feeCost = fee.localizedFiatMoneyAmount(currency: currency)
                    rows.append(.amount(
                        caption: .fee,
                        token: feeValue,
                        fiatMoney: feeCost,
                        display: .byToken,
                        boldPrimaryAmount: false
                    ))
                }
            }
            rows.append(contentsOf: [
                .receivers([receiver], threshold: nil),
                .address(
                    caption: .sender,
                    address: operation.fromAddress.destination,
                    label: .wallet(.common(operation.wallet))
                ),
            ])
        }
        
        reloadData(with: rows)
    }
    
    override func performAction(with pin: String) {
        canDismissInteractively = false
        tableHeaderView.setIcon(progress: .busy)
        layoutTableHeaderView(
            title: R.string.localizable.sending(),
            subtitle: R.string.localizable.signature_request_from(.mixin)
        )
        replaceTrayView(with: nil, animation: .vertical)
        let assetIDs = [sendToken.assetID, receiveToken.assetID]
        Task {
            do {
                switch operation {
                case .mixin(let operation):
                    try await operation.start(pin: pin)
                    EventReporting.report(
                        event: .tradeSpotEnd,
                        tags: [
                            "wallet": "main",
                            "asset_symbol": sendToken.symbol,
                            "asset_level": EventReporting.assetLevel(decimalUSDPrice: sendToken.decimalUSDPrice, decimalAmount: sendAmount)
                        ]
                    )
                    if let missing = try? await session.client.missingAssetIDs(in: Set(assetIDs)) {
                        for assetID in missing {
                            session.managedTasks.submit(RefreshTokenTask(assetID: assetID))
                        }
                    }
                case .web3(let operation):
                    try await operation.start(pin: pin)
                    EventReporting.report(
                        event: .tradeSpotEnd,
                        tags: [
                            "wallet": "web3",
                            "asset_symbol": sendToken.symbol,
                            "asset_level": EventReporting.assetLevel(decimalUSDPrice: sendToken.decimalUSDPrice, decimalAmount: sendAmount)
                        ]
                    )
                    let walletID = operation.wallet.walletID
                    if let missing = try? await session.web3Store.tokens.inexistAssetIDs(walletID: walletID, in: assetIDs) {
                        for assetID in missing {
                            session.managedTasks.submit(SaveWeb3TokenTask(walletID: walletID, assetID: assetID))
                        }
                    }
                }
                UIDevice.current.playPaymentSuccess()
                canDismissInteractively = true
                tableHeaderView.setIcon(progress: .success)
                layoutTableHeaderView(
                    title: R.string.localizable.sending_success(),
                    subtitle: R.string.localizable.swap_message_success()
                )
                tableView.setContentOffset(.zero, animated: true)
                loadFinishedTrayView()
                guard let navigation = UIApplication.shared.homeNavigationController else {
                    return
                }
                if let trade = navigation.viewControllers.last as? TradeViewController {
                    trade.prepareForReuse()
                }
            } catch {
                let errorDescription = await PINVerificationFailureHandler.handle(error: error, client: session.client)
                canDismissInteractively = true
                tableHeaderView.setIcon(progress: .failure)
                let title = R.string.localizable.swap_failed()
                layoutTableHeaderView(title: title,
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
    
}
