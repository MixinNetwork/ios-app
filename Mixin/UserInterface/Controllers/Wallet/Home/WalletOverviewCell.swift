import UIKit
import MixinServices

final class WalletOverviewCell: UICollectionViewCell {
    
    protocol Delegate: AnyObject {
        func walletOverviewCell(_ cell: WalletOverviewCell, didSelectTokenAction action: TokenAction)
        func walletOverviewCell(_ cell: WalletOverviewCell, didSelectImportAction action: WalletOverview.ImportSecretAction)
        func walletOverviewCellDidSelectPendingDeposits(_ cell: WalletOverviewCell)
        func walletOverviewCellDidSelectPendingTransactions(_ cell: WalletOverviewCell)
        func walletOverviewCellDidSelectWatchingAddresses(_ cell: WalletOverviewCell)
    }
    
    @IBOutlet weak var titleStackView: UIStackView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var valueLabel: UILabel!
    @IBOutlet weak var btcValueLabel: UILabel!
    @IBOutlet weak var actionStackView: UIStackView!
    
    weak var delegate: Delegate?
    
    private weak var importSecretButton: UIButton?
    private weak var tokenActionView: TokenActionView?
    private weak var pendingDepositView: WalletPendingDepositView?
    private weak var watchingIndicatorView: WalletWatchingIndicatorView?
    
    override func awakeFromNib() {
        super.awakeFromNib()
        contentView.layer.cornerRadius = 8
        contentView.layer.masksToBounds = true
        titleStackView.setCustomSpacing(10, after: titleLabel)
        titleLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        titleLabel.text = R.string.localizable.total_balance()
        btcValueLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
    }
    
    func load(overview: WalletOverview?) {
        if let overview {
            valueLabel.attributedText = AttributedAmount.attributedString(
                amount: overview.value,
                symbol: Currency.current.code
            )
            btcValueLabel.text = overview.btcValue
        } else {
            valueLabel.text = "-"
            btcValueLabel.text = "-"
        }
    }
    
    func load(action: WalletOverview.Action?) {
        switch action {
        case .importSecret(let action):
            tokenActionView?.removeFromSuperview()
            
            let title = switch action {
            case .importPrivateKey:
                R.string.localizable.import_private_key()
            case .importMnemonics:
                R.string.localizable.import_mnemonic_phrase()
            }
            var config: UIButton.Configuration = .filled()
            config.baseForegroundColor = .white
            config.baseBackgroundColor = R.color.theme()
            var attributes = AttributeContainer()
            attributes.font = UIFontMetrics.default.scaledFont(
                for: .systemFont(ofSize: 14, weight: .medium)
            )
            config.attributedTitle = AttributedString(title, attributes: attributes)
            config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 0, bottom: 14, trailing: 0)
            config.background.cornerRadius = 12
            
            let button: UIButton
            if let b = importSecretButton, b.superview != nil {
                button = b
                button.configuration = config
                button.removeTarget(nil, action: nil, for: .allEvents)
            } else {
                button = UIButton(configuration: config)
                actionStackView.insertArrangedSubview(button, at: 0)
                button.snp.makeConstraints { make in
                    make.width.equalToSuperview().offset(-32)
                }
                importSecretButton = button
            }
            switch action {
            case .importPrivateKey:
                button.addTarget(self, action: #selector(importPrivateKey(_:)), for: .touchUpInside)
            case .importMnemonics:
                button.addTarget(self, action: #selector(importMnemonicPhrases(_:)), for: .touchUpInside)
            }
        case .general, .generalWithoutTrade:
            importSecretButton?.removeFromSuperview()
            let actions: [TokenAction] = switch action {
            case .general:
                [.buy, .receive, .send, .trade]
            case .generalWithoutTrade:
                [.buy, .receive, .send]
            default:
                []
            }
            let actionView: TokenActionView
            if let view = tokenActionView, view.superview != nil {
                actionView = view
                if actionView.actions != actions {
                    actionView.actions = actions
                }
            } else {
                actionView = TokenActionView()
                actionView.actions = actions
                actionView.delegate = self
                actionStackView.insertArrangedSubview(actionView, at: 0)
                actionView.snp.makeConstraints { make in
                    make.width.equalToSuperview()
                }
                self.tokenActionView = actionView
            }
            actionView.badgeActions = {
                var badges: Set<TokenAction> = []
                if actions.contains(.buy), !BadgeManager.shared.hasViewed(identifier: .buy) {
                    badges.insert(.buy)
                }
                if actions.contains(.trade), !BadgeManager.shared.hasViewed(identifier: .trade) {
                    badges.insert(.trade)
                }
                return badges
            }()
        case .none:
            importSecretButton?.removeFromSuperview()
            tokenActionView?.removeFromSuperview()
        }
    }
    
    func load(tray: WalletOverview.Tray?) {
        switch tray {
        case let .watching(description):
            let view: WalletWatchingIndicatorView
            if let watchingIndicatorView {
                view = watchingIndicatorView
            } else {
                view = R.nib.walletWatchingIndicatorView(withOwner: nil)!
                view.button.addTarget(self, action: #selector(revealWatchingAddresses(_:)), for: .touchUpInside)
                view.label.text = description
                actionStackView.addArrangedSubview(view)
                view.snp.makeConstraints { make in
                    make.width.equalToSuperview()
                }
                watchingIndicatorView = view
            }
        case let .pendingDeposits(tokens, snapshots):
            assert(!snapshots.isEmpty)
            let view: WalletPendingDepositView
            if let pendingDepositView {
                view = pendingDepositView
            } else {
                view = R.nib.walletPendingDepositView(withOwner: nil)!
                view.button.removeTarget(self, action: nil, for: .touchUpInside)
                view.button.addTarget(self, action: #selector(revealPendingDeposits(_:)), for: .touchUpInside)
                actionStackView.addArrangedSubview(view)
                view.snp.makeConstraints { make in
                    make.width.equalToSuperview()
                }
                pendingDepositView = view
            }
            view.reload(tokens: tokens, snapshots: snapshots)
        case let .pendingTransactions(transactions):
            assert(!transactions.isEmpty)
            let view: WalletPendingDepositView
            if let pendingDepositView {
                view = pendingDepositView
            } else {
                view = R.nib.walletPendingDepositView(withOwner: nil)!
                view.button.removeTarget(self, action: nil, for: .touchUpInside)
                view.button.addTarget(self, action: #selector(revealPendingTransactions(_:)), for: .touchUpInside)
                actionStackView.addArrangedSubview(view)
                view.snp.makeConstraints { make in
                    make.width.equalToSuperview()
                }
                pendingDepositView = view
            }
            view.reload(pendingTransactions: transactions)
        case nil:
            watchingIndicatorView?.removeFromSuperview()
            pendingDepositView?.removeFromSuperview()
        }
    }
    
    @objc private func importPrivateKey(_ sender: UIButton) {
        delegate?.walletOverviewCell(self, didSelectImportAction: .importPrivateKey)
    }
    
    @objc private func importMnemonicPhrases(_ sender: UIButton) {
        delegate?.walletOverviewCell(self, didSelectImportAction: .importMnemonics)
    }
    
    @objc private func revealPendingDeposits(_ sender: Any) {
        delegate?.walletOverviewCellDidSelectPendingDeposits(self)
    }
    
    @objc private func revealPendingTransactions(_ sender: Any) {
        delegate?.walletOverviewCellDidSelectPendingTransactions(self)
    }
    
    @objc private func revealWatchingAddresses(_ sender: Any) {
        delegate?.walletOverviewCellDidSelectWatchingAddresses(self)
    }
    
}

extension WalletOverviewCell: TokenActionView.Delegate {
    
    func tokenActionView(_ view: TokenActionView, wantsToPerformAction action: TokenAction) {
        delegate?.walletOverviewCell(self, didSelectTokenAction: action)
        switch action {
        case .buy:
            BadgeManager.shared.setHasViewed(identifier: .buy)
            view.badgeActions.remove(.buy)
        case .trade:
            BadgeManager.shared.setHasViewed(identifier: .trade)
            view.badgeActions.remove(.trade)
        case .receive,  .send:
            break
        }
    }
    
}
