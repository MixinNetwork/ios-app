import UIKit
import MixinClient
import SafariServices

final class EditPerpClosingConditionViewController: UIViewController {
    
    private enum InputContent: Int, CaseIterable {
        case percentage
        case price
    }
    
    private struct Input {
        
        enum Value {
            case empty
            case invalid
            case percentage(Decimal)
            case price(Decimal)
        }
        
        var value: Value
        // The sign for unsigned percentage edits, preserved across empty or invalid input.
        var sign: FloatingPointSign
        var hasExplicitSign: Bool
        
    }
    
    @IBOutlet weak var titleView: EditPerpsPositionTitleView!
    
    @IBOutlet weak var inputContentSelectorCollectionView: UICollectionView!
    @IBOutlet weak var inputContentSelectorLayout: UICollectionViewFlowLayout!
    @IBOutlet weak var inputContentSelectorHeightConstraint: NSLayoutConstraint!
    
    @IBOutlet weak var inputSectionView: UIView!
    @IBOutlet weak var inputTitleLabel: UILabel!
    @IBOutlet weak var clearInputButton: UIButton!
    @IBOutlet weak var inputTextField: UITextField!
    @IBOutlet weak var inputTextFieldWidthConstraint: NSLayoutConstraint!
    @IBOutlet weak var fixedInputCollectionView: UICollectionView!
    @IBOutlet weak var fixedInputLayout: UICollectionViewFlowLayout!
    @IBOutlet weak var fixedInputHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var inputDescriptionLabel: UILabel!
    
    @IBOutlet weak var inputErrorLabel: InsetLabel!
    
    @IBOutlet weak var introSectionView: UIView!
    @IBOutlet weak var introTitleLabel: UILabel!
    @IBOutlet weak var introDescriptionLabel: UILabel!
    @IBOutlet weak var introImageView: UIImageView!
    @IBOutlet weak var viewIntroButton: UIButton!
    
    @IBOutlet weak var actionsWrapperView: UIView!
    @IBOutlet weak var cancelButton: UIButton!
    @IBOutlet weak var confirmButton: UIButton!
    
    let session: SignedInSession
    
    var onSet: ((Decimal?) -> ())?
    
    private let side: PerpetualOrderSide
    private let margin: Decimal
    private let orderState: PerpsAutoClosingCondition.OrderState
    private let fixedInputs: [Decimal]
    private let previousAutoClosingPrice: Decimal?
    
    private var viewModel: PerpetualMarketViewModel
    private var condition: PerpsAutoClosingCondition
    private var input: Input
    
    private var inputContent: InputContent {
        didSet {
            session.client.userDefaults.wallet[.perpsClosingConditionInputContent] = inputContent.rawValue
        }
    }
    
    private var inputContentSelectorSizeObserver: NSKeyValueObservation?
    private var inputPrefixLabel: UILabel!
    private var inputSuffixLabel: UILabel!
    private var fixedInputSizeObserver: NSKeyValueObservation?
    
    private var userInputSimulationFormat = Decimal.FormatStyle.number
        .locale(.current)
        .grouping(.never)
        .sign(strategy: .never)
    
    init(
        session: SignedInSession,
        viewModel: PerpetualMarketViewModel,
        side: PerpetualOrderSide,
        margin: Decimal,
        behavior: PerpsAutoClosingCondition.Behavior,
        leverage: Decimal,
        orderState: PerpsAutoClosingCondition.OrderState,
        liquidationPrice: Decimal,
        currentAutoClosingPrice: Decimal?,
    ) {
        self.session = session
        self.side = side
        self.margin = margin
        self.orderState = orderState
        self.fixedInputs = switch behavior {
        case .takeProfit:
            [0.1, 0.25, 0.5, 1]
        case .stopLoss:
            [-0.05, -0.1, -0.25, -0.5]
        }
        self.previousAutoClosingPrice = currentAutoClosingPrice
        self.input = Input(
            value: currentAutoClosingPrice.map { .price($0) } ?? .empty,
            sign: behavior == .stopLoss ? .minus : .plus,
            hasExplicitSign: false,
        )
        self.viewModel = viewModel
        self.condition = PerpsAutoClosingCondition(
            behavior: behavior,
            side: side,
            leverage: leverage,
            margin: margin,
            marketViewModel: viewModel,
            orderState: orderState,
            liquidationPrice: liquidationPrice,
        )
        self.inputContent = InputContent(
            rawValue: session.client.userDefaults.wallet[.perpsClosingConditionInputContent]
        ) ?? .percentage
        let nib = R.nib.editPerpClosingConditionView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        presentationController?.delegate = self
        titleView.iconView.setIcon(tokenIconURL: viewModel.iconURL)
        reloadSubtitle(currentPrice: viewModel.localizedLastPrice)
        titleView.closeButton.addTarget(
            self,
            action: #selector(close(_:)),
            for: .touchUpInside
        )
        
        inputSectionView.layer.cornerRadius = 8
        inputSectionView.layer.masksToBounds = true
        inputTitleLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        clearInputButton.configuration?.attributedTitle = {
            var attributes = AttributeContainer()
            attributes.font = UIFontMetrics.default.scaledFont(
                for: .systemFont(ofSize: 14, weight: .medium)
            )
            return AttributedString(
                R.string.localizable.clear(),
                attributes: attributes
            )
        }()
        clearInputButton.titleLabel?.adjustsFontForContentSizeCategory = true
        inputPrefixLabel = UILabel()
        inputPrefixLabel.font = inputTextField.font
        inputPrefixLabel.textColor = R.color.text()
        inputSuffixLabel = UILabel()
        inputSuffixLabel.font = inputTextField.font
        inputSuffixLabel.textColor = R.color.text()
        inputTextField.leftView = inputPrefixLabel
        inputTextField.rightView = inputSuffixLabel
        inputTextField.delegate = self
        inputTextField.becomeFirstResponder()
        inputContentSelectorLayout.itemSize = UICollectionViewFlowLayout.automaticSize
        inputContentSelectorCollectionView.register(R.nib.segmentCell)
        inputContentSelectorSizeObserver = inputContentSelectorCollectionView.observe(
            \.contentSize,
             options: [.new]
        ) { [weak self] (_, change) in
            guard let newValue = change.newValue, let self else {
                return
            }
            self.inputContentSelectorHeightConstraint.constant = newValue.height
            self.view.layoutIfNeeded()
        }
        inputContentSelectorCollectionView.dataSource = self
        inputContentSelectorCollectionView.delegate = self
        inputContentSelectorCollectionView.reloadData()
        if let item = InputContent.allCases.firstIndex(of: inputContent) {
            let indexPath = IndexPath(item: item, section: 0)
            inputContentSelectorCollectionView.selectItem(
                at: indexPath,
                animated: false,
                scrollPosition: []
            )
        }
        take(input: input)
        reloadInputSection(content: inputContent)
        fixedInputLayout.itemSize = UICollectionViewFlowLayout.automaticSize
        fixedInputCollectionView.register(R.nib.fixedInputCell)
        fixedInputSizeObserver = fixedInputCollectionView.observe(
            \.contentSize,
             options: [.new]
        ) { [weak self] (_, change) in
            guard let newValue = change.newValue, let self else {
                return
            }
            self.fixedInputHeightConstraint.constant = newValue.height
            self.view.layoutIfNeeded()
        }
        fixedInputCollectionView.dataSource = self
        fixedInputCollectionView.delegate = self
        fixedInputCollectionView.reloadData()
        inputErrorLabel.contentInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        
        introSectionView.layer.cornerRadius = 8
        introSectionView.layer.masksToBounds = true
        introTitleLabel.setFont(
            scaledFor: .systemFont(ofSize: 16, weight: .medium),
            adjustForContentSize: true
        )
        introDescriptionLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        viewIntroButton.configuration?.attributedTitle = {
            var attributes = AttributeContainer()
            attributes.font = UIFontMetrics.default.scaledFont(
                for: .systemFont(ofSize: 14, weight: .medium)
            )
            return AttributedString(
                R.string.localizable.learn_more(),
                attributes: attributes
            )
        }()
        viewIntroButton.titleLabel?.adjustsFontForContentSizeCategory = true
        
        actionsWrapperView.snp.makeConstraints { make in
            make.bottom.equalTo(view.keyboardLayoutGuide.snp.top)
        }
        var actionButtonAttributes = AttributeContainer()
        actionButtonAttributes.font = UIFont.preferredFont(forTextStyle: .callout)
        cancelButton.configuration?.attributedTitle = AttributedString(
            R.string.localizable.cancel(),
            attributes: actionButtonAttributes
        )
        cancelButton.titleLabel?.adjustsFontForContentSizeCategory = true
        confirmButton.configuration?.attributedTitle = AttributedString(
            R.string.localizable.set(),
            attributes: actionButtonAttributes
        )
        confirmButton.titleLabel?.adjustsFontForContentSizeCategory = true
        
        switch condition.behavior {
        case .takeProfit:
            titleView.titleLabel.text = R.string.localizable.edit_auto_closing_title(
                R.string.localizable.take_profit(),
                side.localizedName,
                viewModel.market.tokenSymbol,
            )
            inputTitleLabel.text = R.string.localizable.take_profit_when()
            introSectionView.isHidden = session.badges.hasViewed(.perpsTakeProfit)
            if !introSectionView.isHidden {
                introTitleLabel.text = R.string.localizable.take_profit_intro_title()
                introDescriptionLabel.text = R.string.localizable.take_profit_intro_description()
                introImageView.image = R.image.take_profit_intro()
            }
        case .stopLoss:
            titleView.titleLabel.text = R.string.localizable.edit_auto_closing_title(
                R.string.localizable.stop_loss(),
                side.localizedName,
                viewModel.market.tokenSymbol,
            )
            inputTitleLabel.text = R.string.localizable.stop_loss_when()
            introSectionView.isHidden = session.badges.hasViewed(.perpsStopLoss)
            if !introSectionView.isHidden {
                introTitleLabel.text = R.string.localizable.stop_loss_intro_title()
                introDescriptionLabel.text = R.string.localizable.stop_loss_intro_description()
                introImageView.image = R.image.stop_loss_intro()
            }
        }
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadMarkets(_:)),
            name: PerpsMarketDAO.marketsDidUpdateNotification,
            object: nil
        )
    }
    
    @IBAction func close(_ sender: Any) {
        presentingViewController?.dismiss(animated: true)
    }
    
    @IBAction func clearInput(_ sender: Any) {
        input.sign = condition.behavior == .stopLoss ? .minus : .plus
        inputTextField.text = nil
        inputEditingChanged(inputTextField)
    }
    
    @IBAction func inputEditingChanged(_ textField: UITextField) {
        input.hasExplicitSign = false
        if let text = textField.text, !text.isEmpty {
            var numberText = text
            if inputContent == .percentage {
                numberText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "−", with: "-")
                switch numberText.first {
                case "-":
                    input.sign = .minus
                    input.hasExplicitSign = true
                case "+":
                    input.sign = .plus
                    input.hasExplicitSign = true
                default:
                    break
                }
            }
            if numberText.rangeOfCharacter(from: .decimalDigits) != nil,
               let number = Decimal(string: numberText, locale: .current)
            {
                input.value = switch inputContent {
                case .percentage:
                    .percentage(abs(number) / 100 * (input.sign == .minus ? -1 : 1))
                case .price:
                    number != 0 ? .price(number) : .invalid
                }
            } else {
                input.value = .invalid
            }
        } else {
            input.value = .empty
        }
        take(input: input)
        updateInputLayout(textField)
    }
    
    @IBAction func dismissIntro(_ sender: Any) {
        switch condition.behavior {
        case .takeProfit:
            session.badges.markViewed(.perpsTakeProfit)
        case .stopLoss:
            session.badges.markViewed(.perpsStopLoss)
        }
        introSectionView.isHidden = true
    }
    
    @IBAction func viewIntro(_ sender: Any) {
        let url = switch condition.behavior {
        case .takeProfit:
            URL.perpsTakeProfit
        case .stopLoss:
            URL.perpsStopLoss
        }
        let safari = SFSafariViewController(url: url)
        present(safari, animated: true)
    }
    
    @IBAction func confirmSetting(_ sender: Any) {
        if condition.price == 0 {
            onSet?(nil)
        } else {
            onSet?(condition.price)
        }
        presentingViewController?.dismiss(animated: true)
    }
    
    @objc private func reloadMarkets(_ notification: Notification) {
        let marketID = viewModel.market.marketID
        Task { [session, weak self] in
            do {
                guard let market = try await session.perpsStore.markets.market(marketID: marketID) else {
                    return
                }
                let viewModel = PerpetualMarketViewModel(market: market)
                guard let self else {
                    return
                }
                let previousCondition = self.condition
                self.viewModel = viewModel
                self.condition = PerpsAutoClosingCondition(
                    behavior: previousCondition.behavior,
                    side: self.side,
                    leverage: previousCondition.leverage,
                    margin: self.margin,
                    marketViewModel: viewModel,
                    orderState: self.orderState,
                    liquidationPrice: previousCondition.liquidationPrice,
                )
                self.reloadSubtitle(currentPrice: viewModel.localizedLastPrice)
                self.take(input: self.input)
                switch (self.input.value, self.inputContent) {
                case (.percentage, .price), (.price, .percentage):
                    self.reloadInputSection(content: self.inputContent)
                default:
                    break
                }
            } catch {
                session.client.logs.reportWalletError(error, category: "EditPerpClosingConditionViewController")
            }
        }
    }
    
    private func reloadSubtitle(currentPrice: String) {
        switch orderState {
        case .draft:
            let text = NSMutableAttributedString(
                string: R.string.localizable.auto_close_subtitle_before_open(currentPrice),
                attributes: [
                    .font: UIFont.preferredFont(forTextStyle: .caption1),
                    .foregroundColor: R.color.text_quaternary()!,
                ]
            )
            if let range = text.string.range(of: currentPrice, options: .backwards) {
                text.setAttributes(
                    [.foregroundColor: R.color.text_tertiary()!],
                    range: NSRange(range, in: text.string)
                )
            }
            titleView.subtitleLabel.attributedText = text
        case .open(let entryPrice, _):
            let entryPrice = entryPrice.formatted(viewModel.userDisplayPriceFormatStyle)
            let text = NSMutableAttributedString(
                string: R.string.localizable.auto_close_subtitle_after_open(
                    entryPrice,
                    currentPrice
                ),
                attributes: [.foregroundColor: R.color.text_quaternary()!]
            )
            if let range = text.string.range(of: entryPrice) {
                text.setAttributes(
                    [.foregroundColor: R.color.text_tertiary()!],
                    range: NSRange(range, in: text.string)
                )
            }
            if let range = text.string.range(of: currentPrice, options: .backwards) {
                text.setAttributes(
                    [.foregroundColor: R.color.text_tertiary()!],
                    range: NSRange(range, in: text.string)
                )
            }
            titleView.subtitleLabel.attributedText = text
        }
    }
    
    private func reloadInputSection(content: InputContent) {
        input.hasExplicitSign = false
        switch content {
        case .percentage:
            inputTextField.placeholder = switch condition.behavior {
            case .takeProfit:
                R.string.localizable.profit_reaches_percent()
            case .stopLoss:
                R.string.localizable.loss_reaches_percent()
            }
            let percentage: Decimal? = switch input.value {
            case .percentage(let percentage):
                percentage
            case .price(let price):
                condition.percentage(price: price)
            case .empty, .invalid:
                nil
            }
            if let percentage {
                input.sign = percentage.sign
                inputTextField.text = (percentage * 100)
                    .formatted(userInputSimulationFormat)
            } else {
                inputTextField.text = nil
            }
        case .price:
            inputTextField.placeholder = R.string.localizable.price_reaches_dollar()
            switch SignPosition.currency {
            case .left:
                inputPrefixLabel.text = "$"
                inputSuffixLabel.text = nil
            case .right:
                inputPrefixLabel.text = nil
                inputSuffixLabel.text = "$"
            }
            let price: Decimal? = switch input.value {
            case .price(let price):
                price
            case .percentage(let percentage):
                condition.roundedPrice(percentage: percentage)
            case .empty, .invalid:
                nil
            }
            inputTextField.text = price.map { price in
                price.formatted(
                    userInputSimulationFormat
                        .sign(strategy: .automatic)
                        .rounded(rule: .toNearestOrAwayFromZero)
                        .precision(.fractionLength(0...viewModel.market.priceScale))
                )
            }
        }
        updateInputLayout(inputTextField)
    }
    
    private func updateInputLayout(_ textField: UITextField) {
        if inputContent == .percentage {
            let sign = input.hasExplicitSign ? "" : (input.sign == .minus ? "-" : "+")
            switch SignPosition.percentage {
            case .left:
                inputPrefixLabel.text = sign + "%"
                inputSuffixLabel.text = nil
            case .right:
                inputPrefixLabel.text = sign
                inputSuffixLabel.text = "%"
            }
        }
        if let input = textField.text, !input.isEmpty {
            textField.leftViewMode = .always
            textField.rightViewMode = .always
            var attributes: [NSAttributedString.Key: Any] = [:]
            if let font = textField.font {
                attributes[.font] = font
            }
            let width = (input as NSString).size(withAttributes: attributes).width
            + (textField.leftView?.intrinsicContentSize.width ?? 0)
            + (textField.rightView?.intrinsicContentSize.width ?? 0)
            inputTextFieldWidthConstraint.constant = ceil(width)
            clearInputButton.isHidden = false
        } else {
            textField.leftViewMode = .never
            textField.rightViewMode = .never
            inputTextFieldWidthConstraint.constant = UIView.layoutFittingExpandedSize.width
            clearInputButton.isHidden = true
        }
        inputSectionView.layoutIfNeeded()
    }
    
    private func take(input: Input) {
        do {
            switch input.value {
            case .empty, .invalid:
                try condition.setPrice(0)
                inputDescriptionLabel.text = R.string.localizable.auto_close_description()
                inputErrorLabel.isHidden = true
                switch input.value {
                case .empty:
                    confirmButton.isEnabled = previousAutoClosingPrice != nil
                default:
                    confirmButton.isEnabled = false
                }
                return
            case .percentage(let percentage):
                try condition.setPercentage(percentage)
            case .price(let price):
                try condition.setPrice(price)
            }
            if margin == 0 {
                inputDescriptionLabel.text = R.string.localizable.auto_close_description()
            } else {
                let maxChange = condition.maxChange()
                let description = NSMutableAttributedString(
                    string: R.string.localizable.perps_estimated_profit(maxChange.localized),
                    attributes: [.foregroundColor: R.color.text_quaternary()!]
                )
                if let range = description.string.range(of: maxChange.localized, options: .backwards) {
                    description.setAttributes(
                        [.foregroundColor: MarketColor.byValue(maxChange.value).uiColor],
                        range: NSRange(range, in: description.string)
                    )
                }
                inputDescriptionLabel.attributedText = description
            }
            inputErrorLabel.isHidden = true
            confirmButton.isEnabled = condition.price > 0
        } catch {
            // Keep the rejected input, but discard values validated for a previous input.
            try? condition.setPrice(0)
            inputDescriptionLabel.text = R.string.localizable.auto_close_description()
            inputErrorLabel.text = switch error {
            case let .mustHigherThan(lowest):
                R.string.localizable.the_price_must_higher_than(
                    lowest.formatted(viewModel.userDisplayPriceFormatStyle)
                )
            case let .mustLowerThan(highest):
                R.string.localizable.the_price_must_lower_than(
                    highest.formatted(viewModel.userDisplayPriceFormatStyle)
                )
            case .unavailableFeeRate, .unavailableLastPrice:
                nil
            }
            inputErrorLabel.isHidden = inputErrorLabel.text == nil
            confirmButton.isEnabled = false
        }
    }
    
}

extension EditPerpClosingConditionViewController: UIAdaptivePresentationControllerDelegate {
    
    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        false
    }
    
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        
    }
    
}

extension EditPerpClosingConditionViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch collectionView {
        case inputContentSelectorCollectionView:
            InputContent.allCases.count
        case fixedInputCollectionView:
            fixedInputs.count
        default:
            0
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch collectionView {
        case inputContentSelectorCollectionView:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.explore_segment, for: indexPath)!
            switch InputContent(rawValue: indexPath.item)! {
            case .percentage:
                cell.label.text = R.string.localizable.pnl()
            case .price:
                cell.label.text = R.string.localizable.price()
            }
            return cell
        case fixedInputCollectionView:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.fixed_input, for: indexPath)!
            let value = fixedInputs[indexPath.item]
            cell.label.text = PercentageFormatter.string(
                from: value,
                format: .precision,
                sign: .always
            )
            return cell
        default:
            return UICollectionViewCell()
        }
    }
    
}

extension EditPerpClosingConditionViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, shouldDeselectItemAt indexPath: IndexPath) -> Bool {
        false
    }
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch collectionView {
        case inputContentSelectorCollectionView:
            inputContent = InputContent(rawValue: indexPath.item)!
            reloadInputSection(content: inputContent)
            collectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: true)
        case fixedInputCollectionView:
            collectionView.deselectItem(at: indexPath, animated: true)
            let percentage = fixedInputs[indexPath.item]
            input = Input(
                value: .percentage(percentage),
                sign: percentage.sign,
                hasExplicitSign: false,
            )
            take(input: input)
            reloadInputSection(content: inputContent)
        default:
            break
        }
    }
    
}

extension EditPerpClosingConditionViewController: UITextFieldDelegate {
    
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let newText = ((textField.text ?? "") as NSString)
            .replacingCharacters(in: range, with: string)
        guard !newText.contains("e"), !newText.contains("E") else {
            return false
        }
        if newText.isEmpty || string.isEmpty || inputContent == .percentage {
            return true
        } else if let value = Decimal(string: newText, locale: .current) {
            return value.numberOfSignificantFractionalDigits <= viewModel.market.priceScale
        } else {
            return false
        }
    }
    
}
