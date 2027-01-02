import UIKit
import MixinClient

class PerpsMarginInputViewController: UIViewController {
    
    @IBOutlet weak var marginView: UIView!
    @IBOutlet weak var marginContentStackView: UIStackView!
    @IBOutlet weak var marginTitleLabel: UILabel!
    @IBOutlet weak var marginNetworkLabel: UILabel!
    @IBOutlet weak var marginTokenSelectorStackView: UIStackView!
    @IBOutlet weak var marginAmountTextField: UITextField!
    @IBOutlet weak var marginTokenIconView: BadgeIconView!
    @IBOutlet weak var marginTokenSymbolLabel: UILabel!
    @IBOutlet weak var marginTokenFooterStackView: UIStackView!
    @IBOutlet weak var marginTokenBalanceButton: UIButton!
    @IBOutlet weak var marginTokenDepositButton: UIButton!
    @IBOutlet weak var marginTokenNameLabel: UILabel!
    @IBOutlet weak var marginLoadingView: ActivityIndicatorView!
    
    let session: SignedInSession
    
    let leaderPosition: TradeURL.LeaderPosition?
    
    var marginAmount: Decimal
    
    var marginTokens: [MixinTokenItem] = []
    var marginToken: MixinTokenItem? {
        didSet {
            guard let token = marginToken else {
                marginTokenDepositButton.isHidden = true
                marginAmountTextField.inputAccessoryView = nil
                return
            }
            marginNetworkLabel.text = token.depositNetworkName
            marginTokenIconView.setIcon(token: token)
            marginTokenSymbolLabel.text = token.symbol
            marginTokenBalanceButton.configuration?.attributedTitle = AttributedString(
                CurrencyFormatter.localizedString(
                    from: token.decimalBalance,
                    format: .precision,
                    sign: .never
                ),
                attributes: {
                    var attributes = AttributeContainer()
                    attributes.font = .preferredFont(forTextStyle: .caption1)
                    return attributes
                }()
            )
            marginTokenDepositButton.isHidden = token.decimalBalance > 0
            marginTokenNameLabel.text = token.name
        }
    }
    
    private let marginAmountPrecisionValidator = MarginAmountPrecisionValidator()
    
    init(
        session: SignedInSession,
        leaderPosition: TradeURL.LeaderPosition?,
        nibName: String?,
        bundle: Bundle?
    ) {
        self.session = session
        self.leaderPosition = leaderPosition
        self.marginAmount = leaderPosition?.margin ?? 0
        super.init(nibName: nibName, bundle: bundle)
    }
    
    init(
        session: SignedInSession,
        marginAmount: Decimal,
        nibName: String?,
        bundle: Bundle?,
    ) {
        self.session = session
        self.leaderPosition = nil
        self.marginAmount = marginAmount
        super.init(nibName: nibName, bundle: bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        marginView.layer.cornerRadius = 8
        marginView.layer.masksToBounds = true
        marginContentStackView.setCustomSpacing(0, after: marginTokenSelectorStackView)
        marginTitleLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
        marginTitleLabel.text = R.string.localizable.amount()
        marginNetworkLabel.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
        marginAmountTextField.delegate = marginAmountPrecisionValidator
        if marginAmount > 0 {
            marginAmountTextField.text = CurrencyFormatter.localizedString(
                from: marginAmount,
                format: .precision,
                sign: .never,
            )
        }
        marginTokenFooterStackView.setCustomSpacing(0, after: marginTokenBalanceButton)
        marginTokenBalanceButton.titleLabel?.adjustsFontForContentSizeCategory = true
        marginTokenDepositButton.configuration?.attributedTitle = {
            var attributes = AttributeContainer()
            attributes.font = UIFont.preferredFont(forTextStyle: .caption1)
            return AttributedString(R.string.localizable.add(), attributes: attributes)
        }()
        marginTokenDepositButton.titleLabel?.adjustsFontForContentSizeCategory = true
        marginLoadingView.startAnimating()
        
        reloadMarginTokens()
    }
    
    @IBAction func editMarginAmount(_ textField: UITextField) {
        let amount: Decimal = if let text = textField.text {
            Decimal(string: text, locale: .current) ?? 0
        } else {
            0
        }
        self.marginAmount = amount
    }
    
    @IBAction func pickMarginToken(_ sender: Any) {
        let selector = SimpleTokenSelectorViewController(
            tokens: marginTokens,
            selectedAssetID: marginToken?.assetID
        )
        selector.onSelected = { token in
            let mixinToken = token as? MixinTokenItem
            self.marginToken = mixinToken
            
            var tags: [String: String] = [:]
            if let token = mixinToken {
                tags = ["asset_symbol": token.symbol]
                if let chain = token.chain?.name {
                    tags["chain"] = chain
                }
            }
            self.reportMarginTokenSelection(tags: tags)
            
            self.dismiss(animated: true)
        }
        present(selector, animated: true, completion: nil)
    }
    
    @IBAction func inputTokenBalance(_ sender: Any) {
        
    }
    
    @IBAction func depositMarginToken(_ sender: Any) {
        guard let marginToken else {
            return
        }
        let selector = AddTokenMethodSelectorViewController(token: marginToken)
        selector.delegate = self
        present(selector, animated: true)
    }
    
    func inputAmount(withBalanceMultipliedBy balanceMultiplier: Decimal) {
        guard let token = marginToken else {
            return
        }
        marginAmount = token.decimalBalance * balanceMultiplier
        marginAmountTextField.text = CurrencyFormatter.localizedString(
            from: marginAmount,
            format: .precision,
            sign: .never,
        )
    }
    
    func reportPercentageInput(percent: String) {
        
    }
    
    func reportMarginTokenSelection(tags: [String: String]) {
        
    }
    
    private func reloadMarginTokens() {
        Task { [weak self, session] in
            do {
                do {
                    let assetIDs = try await session.route.perps.acceptedOrderAssets()
                    let orders = assetIDs.enumerated().reduce(into: [String: Int]()) { result, item in
                        result[item.element] = item.offset
                    }
                    let comparator = MarginTokenComparator(orders: orders)
                    let tokens = try await session.client.tokenItems(with: assetIDs)
                        .filter(\.isDisplayable)
                        .sorted(using: comparator)
                    if let self, !tokens.isEmpty {
                        self.marginTokens = tokens
                        if self.marginToken == nil {
                            // Keep the user's selection when retrying
                            self.marginToken = tokens.first
                        }
                        self.marginTokenSelectorStackView.alpha = 1
                        self.marginTokenFooterStackView.alpha = 1
                        self.marginLoadingView.stopAnimating()
                    }
                    let missingIDs = Set(assetIDs).subtracting(tokens.map(\.assetID))
                    guard !missingIDs.isEmpty, self != nil else {
                        return
                    }
                    let missing = try await session.client.http.safeTokens(ids: missingIDs)
                    var items = tokens
                    for token in missing where token.isDisplayable {
                        let chain = try await session.client.chains.fetch(id: token.chainID)
                        items.append(MixinTokenItem(token: token, balance: "0", isHidden: false, chain: chain))
                    }
                    guard let self else {
                        return
                    }
                    items.sort(using: comparator)
                    self.marginTokens = items
                    if self.marginToken == nil {
                        self.marginToken = items.first
                    }
                    self.marginTokenSelectorStackView.alpha = 1
                    self.marginTokenFooterStackView.alpha = 1
                    self.marginLoadingView.stopAnimating()
                } catch {
                    guard !MixinClientError.isLifecycleInterruption(error) else {
                        return
                    }
                    try await Task.sleep(for: .seconds(5))
                    self?.reloadMarginTokens()
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "PerpsMarginInputViewController")
            }
        }
    }
    
}

extension PerpsMarginInputViewController: AddTokenMethodSelectorViewController.Delegate {
    
    func addTokenMethodSelectorViewController(
        _ viewController: AddTokenMethodSelectorViewController,
        didPickMethod method: AddTokenMethodSelectorViewController.Method
    ) {
        guard let token = marginToken, let navigationController else {
            return
        }
        switch method {
        case .trade:
            var viewControllers = navigationController.viewControllers
            let index = viewControllers.firstIndex { viewController in
                viewController is TradeViewController
                || viewController is PerpetualMarketViewController
            }
            if let index {
                let count = viewControllers.count - index
                viewControllers.removeLast(count)
            }
            UserOperationAnalytics.tradeSource = .perpsMarginInput
            let trade = TradeViewController(
                session: session,
                wallet: .privacy,
                trading: .simpleSpot,
                sendAssetID: nil,
                receiveAssetID: token.assetID,
                referral: nil
            )
            if let trade {
                viewControllers.append(trade)
                navigationController.setViewControllers(viewControllers, animated: true)
            }
        case .deposit:
            let deposit = DepositViewController(session: session, token: token, switchingBetweenNetworks: false)
            navigationController.pushViewController(replacingCurrent: deposit, animated: true)
        }
    }
    
}

extension PerpsMarginInputViewController {
    
    private final class MarginAmountPrecisionValidator: NSObject, UITextFieldDelegate {
        
        var precision = MixinToken.internalPrecision
        
        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            let oldText = textField.text ?? ""
            let newText = (oldText as NSString).replacingCharacters(in: range, with: string)
            if newText.isEmpty || newText.count < oldText.count {
                return true
            } else if let value = Decimal(string: newText, locale: .current) {
                return value.numberOfSignificantFractionalDigits <= precision
            } else {
                return false
            }
        }
        
    }
    
    private struct MarginTokenComparator: SortComparator {
        
        var order: SortOrder = .forward
        
        private let orders: [String: Int]
        
        init(orders: [String: Int]) {
            self.orders = orders
        }
        
        func compare(_ lhs: MixinTokenItem, _ rhs: MixinTokenItem) -> ComparisonResult {
            let result = withUnsafePointer(to: lhs.decimalBalance) { l in
                withUnsafePointer(to: rhs.decimalBalance) { r in
                    NSDecimalCompare(l, r)
                }
            }
            let forwardResult: ComparisonResult
            switch result {
            case .orderedAscending:
                forwardResult = .orderedDescending
            case .orderedDescending:
                forwardResult = .orderedAscending
            case .orderedSame:
                let l = orders[lhs.assetID] ?? -1
                let r = orders[rhs.assetID] ?? -1
                forwardResult = if l > r {
                    .orderedDescending
                } else if l == r {
                    .orderedSame
                } else {
                    .orderedAscending
                }
            }
            return switch order {
            case .forward:
                 forwardResult
            case .reverse:
                switch forwardResult {
                case .orderedAscending:
                        .orderedDescending
                case .orderedDescending:
                        .orderedAscending
                case .orderedSame:
                        .orderedSame
                }
            }
        }
        
    }
    
}
