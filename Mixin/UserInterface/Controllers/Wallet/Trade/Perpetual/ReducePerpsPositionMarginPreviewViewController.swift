import UIKit
import MixinClient

final class ReducePerpsPositionMarginPreviewViewController: WalletIdentifyingAuthenticationPreviewViewController {
    
    private let wallet: Wallet
    private let marketViewModel: PerpetualMarketViewModel
    private let positionViewModel: PerpetualPositionViewModel
    private let reducingMargin: Decimal
    private let onDismissAfterSuccess: (() -> Void)?
    
    private var hasSucceeded = false
    
    init(
        session: SignedInSession,
        wallet: Wallet,
        marketViewModel: PerpetualMarketViewModel,
        positionViewModel: PerpetualPositionViewModel,
        reducingMargin: Decimal,
        onDismissAfterSuccess: (() -> Void)?,
    ) {
        self.wallet = wallet
        self.marketViewModel = marketViewModel
        self.positionViewModel = positionViewModel
        self.reducingMargin = reducingMargin
        self.onDismissAfterSuccess = onDismissAfterSuccess
        super.init(session: session, wallet: wallet, warnings: [])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        tableHeaderView.setTokenIcon(url: marketViewModel.iconURL)
        tableHeaderView.titleLabel.text = R.string.localizable.perps_confirm_reduce_margin()
        tableHeaderView.subtitleTextView.text = R.string.localizable.signature_request_from(.mixin)
        
        Task { [session] in
            let receivingToken = try? await session.client.tokenItem(
                assetID: positionViewModel.position.settleAssetID
            )
            
            var rows: [Row] = [
                .perpsPositions([(
                    iconURL: marketViewModel.iconURL,
                    name: marketViewModel.market.displaySymbol,
                    side: positionViewModel.side,
                    leverage: nil
                )])
            ]
            if let token = receivingToken {
                let count = CurrencyFormatter.localizedString(
                    from: reducingMargin,
                    format: .precision,
                    sign: .always,
                    symbol: .custom(token.symbol),
                )
                let change = StyledAssetChange(
                    token: token,
                    amount: count,
                    amountStyle: .secondary,
                )
                rows.append(.assetChanges(
                    title: R.string.localizable.estimated_receive(),
                    changes: [change],
                ))
            }
            rows.append(
                .wallet(caption: .receiver, wallet: wallet, threshold: nil)
            )
            reloadData(with: rows)
        }
    }
    
    override func confirm(_ sender: Any) {
        super.confirm(sender)
        EventReporting.report(event: .tradePerpsReduceMarginPreviewConfirm)
    }
    
    override func close(_ sender: Any) {
        super.close(sender)
        if !hasSucceeded {
            EventReporting.report(event: .tradePerpsReduceMarginPreviewCancel)
        }
    }
    
    override func performAction(with pin: String) {
        canDismissInteractively = false
        tableHeaderView.setIcon(progress: .busy)
        layoutTableHeaderView(
            title: R.string.localizable.perps_reducing_margin(),
            subtitle: R.string.localizable.signature_request_from(.mixin)
        )
        replaceTrayView(with: nil, animation: .vertical)
        let positionID = positionViewModel.position.positionID
        let amount = reducingMargin.formatted(
            MixinToken.transferCanonicalFormatStyle
        )
        Task {
            do {
                try await session.tip.verifyPIN(pin)
                try await session.route.perps.decreaseMargin(
                    positionID: positionID,
                    amount: amount,
                )
                UIDevice.current.playPaymentSuccess()
                canDismissInteractively = true
                hasSucceeded = true
                tableHeaderView.setIcon(progress: .success)
                layoutTableHeaderView(
                    title: R.string.localizable.perps_margin_submitted(),
                    subtitle: R.string.localizable.position_submitted_description(),
                )
                tableView.setContentOffset(.zero, animated: true)
                loadFinishedTrayView()
                if let onDismissAfterSuccess {
                    onDismiss = onDismissAfterSuccess
                }
                EventReporting.report(event: .tradePerpsReduceMarginEnd)
            } catch {
                let errorDescription = await PINVerificationFailureHandler.handle(error: error, client: session.client)
                canDismissInteractively = true
                tableHeaderView.setIcon(progress: .failure)
                layoutTableHeaderView(
                    title: R.string.localizable.perps_reducing_margin_failed(),
                    subtitle: errorDescription,
                    style: .destructive
                )
                tableView.setContentOffset(.zero, animated: true)
                switch error {
                case HTTPClient.HTTPClientError.response(.malformedPin),
                     HTTPClient.HTTPClientError.response(.incorrectPIN),
                     TIPNode.Error.response(.incorrectPIN),
                     TIPNode.Error.response(.internalServer):
                    loadDoubleButtonTrayView(
                        leftTitle: R.string.localizable.cancel(),
                        leftAction: #selector(close(_:)),
                        rightTitle: R.string.localizable.retry(),
                        rightAction: #selector(confirm(_:)),
                        animation: .vertical
                    )
                default:
                    loadSingleButtonTrayView(
                        title: R.string.localizable.got_it(),
                        action: #selector(close(_:))
                    )
                }
            }
        }
    }
    
}
