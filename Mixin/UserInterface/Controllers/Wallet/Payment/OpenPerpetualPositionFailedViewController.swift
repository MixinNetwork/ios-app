import UIKit
import MixinClient

final class OpenPerpetualPositionFailedViewController: WalletIdentifyingAuthenticationPreviewViewController {
    
    private let wallet: Wallet
    private let marketViewModel: PerpetualMarketViewModel
    private let openedPosition: PerpetualPositionItem
    private let leaderPosition: TradeURL.LeaderPosition
    private let presentMarketViewOnSuccess: Bool
    
    init(
        session: SignedInSession,
        wallet: Wallet,
        viewModel: PerpetualMarketViewModel,
        openedPosition: PerpetualPositionItem,
        leaderPosition: TradeURL.LeaderPosition,
        presentMarketViewOnSuccess: Bool,
    ) {
        self.wallet = wallet
        self.marketViewModel = viewModel
        self.openedPosition = openedPosition
        self.leaderPosition = leaderPosition
        self.presentMarketViewOnSuccess = presentMarketViewOnSuccess
        super.init(session: session, wallet: wallet, warnings: [])
    }
    
    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        tableHeaderView.setTokenIcon(url: marketViewModel.iconURL)
        layoutTableHeaderView(
            title: R.string.localizable.position_opening_failed(),
            subtitle: R.string.localizable.error_already_had_open_position(),
            style: .destructive
        )
        
        var rows: [Row] = [
            .perpsPositions([(
                iconURL: marketViewModel.iconURL,
                name: marketViewModel.market.displaySymbol,
                side: leaderPosition.side,
                leverage: nil
            )]),
        ]
        if let leverage = leaderPosition.leverage {
            let multiplier = PerpetualLeverage.stringRepresentation(multiplier: leverage)
            let direction = switch leaderPosition.side {
            case .long:
                R.string.localizable.long_asset(multiplier)
            case .short:
                R.string.localizable.short_asset(multiplier)
            }
            if let margin = leaderPosition.margin {
                let profit = PerpetualChangeSimulation.profit(
                    side: leaderPosition.side,
                    margin: margin,
                    leverageMultiplier: Decimal(leverage),
                    priceChangePercent: 0.01
                )
                rows.append(.doubleLineInfo(
                    caption: .string(R.string.localizable.direction()),
                    primary: direction,
                    secondary: .plain(profit),
                    infoAction: nil,
                ))
            } else {
                rows.append(.info(
                    caption: .string(R.string.localizable.direction()),
                    content: direction,
                    action: nil,
                ))
            }
        } else {
            let direction = switch leaderPosition.side {
            case .long:
                R.string.localizable.long()
            case .short:
                R.string.localizable.short()
            }
            rows.append(.info(
                caption: .string(R.string.localizable.direction()),
                content: direction,
                action: nil,
            ))
        }
        
        if let margin = leaderPosition.margin {
            let amount = CurrencyFormatter.localizedString(
                from: margin,
                format: .precision,
                sign: .never,
                symbol: .custom(marketViewModel.market.quoteSymbol)
            )
            rows.append(.info(
                caption: .string(R.string.localizable.amount()),
                content: amount,
                action: nil,
            ))
        }
        
        rows.append(.info(
            caption: .string(R.string.localizable.entry_price()),
            content: marketViewModel.localizedLastPrice,
            action: nil,
        ))
        
        rows.append(.wallet(caption: .sender, wallet: wallet, threshold: nil))
        
        reloadData(with: rows)
    }
    
    override func loadInitialTrayView(animated: Bool) {
        let leverageMatches = if let leaderLeverage = leaderPosition.leverage {
            leaderLeverage == openedPosition.leverage
        } else {
            true
        }
        if leaderPosition.side.rawValue == openedPosition.side && leverageMatches {
            loadDoubleButtonTrayView(
                leftTitle: R.string.localizable.cancel(),
                leftAction: #selector(close(_:)),
                rightTitle: R.string.localizable.add_position(),
                rightAction: #selector(addPosition(_:)),
                animation: animated ? .vertical : nil
            )
        } else {
            loadSingleButtonTrayView(
                title: R.string.localizable.cancel(),
                action: #selector(close(_:))
            )
        }
    }
    
    @objc private func addPosition(_ sender: Any) {
        let positionViewModel = PerpetualPositionViewModel(
            wallet: wallet,
            position: openedPosition
        )
        presentingViewController?.dismiss(
            animated: true
        ) { [wallet, marketViewModel, leaderPosition, positionViewModel, presentMarketViewOnSuccess] in
            let addPosition = AddToPerpsPositionViewController(
                session: self.session,
                wallet: wallet,
                adding: .position,
                marketViewModel: marketViewModel,
                positionViewModel: positionViewModel,
                source: .leader(leaderPosition),
                presentMarketViewOnSuccess: presentMarketViewOnSuccess,
            )
            UIApplication.shared.homeContainerViewController?.present(addPosition, animated: true)
        }
    }
    
}
