import UIKit
import MixinServices

final class ClosePerpsPositionViewController: ReduceToPerpsPositionViewController {
    
    override var marketViewModel: PerpetualMarketViewModel {
        didSet {
            hasValidQuantityScale = true
            refreshInput(refreshValidation: false)
        }
    }
    
    override var positionViewModel: PerpetualPositionViewModel {
        didSet {
            refreshInput(refreshValidation: true)
        }
    }
    
    override var totalAmount: Decimal {
        positionViewModel.decimalQuantity * positionViewModel.position.decimalMarkPrice
    }
    
    private var receivingDescription: DescriptionRow!
    private var marginDescription: DescriptionRow!
    private var sizeDescription: DescriptionRow!
    private var feeDescription: DescriptionRow!
    private var hasValidQuantityScale: Bool
    private var validatedQuantity: Decimal?
    
    private var isPartialReduction: Bool {
        if hasValidQuantityScale, let validatedQuantity {
            validatedQuantity != positionViewModel.decimalQuantity
        } else {
            false
        }
    }
    
    override init(
        wallet: Wallet,
        marketViewModel: PerpetualMarketViewModel,
        positionViewModel: PerpetualPositionViewModel,
        initialPercentage: Decimal,
    ) {
        self.hasValidQuantityScale = marketViewModel.market.quantityScale != 0
        super.init(
            wallet: wallet,
            marketViewModel: marketViewModel,
            positionViewModel: positionViewModel,
            initialPercentage: initialPercentage,
        )
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        titleView.titleLabel.text = R.string.localizable.perps_close_position_title(
            positionViewModel.side.localizedName,
            marketViewModel.market.tokenSymbol
        )
        valueTitleLabel.text = R.string.localizable.perps_position_amount()
        receivingDescription = addDescription(
            title: R.string.localizable.estimated_receive(),
            infoAction: nil,
            showsActivityIndicator: false,
        )
        marginDescription = addDescription(
            title: R.string.localizable.margin(),
            infoAction: #selector(introduceMargin(_:)),
            showsActivityIndicator: false,
        )
        sizeDescription = addDescription(
            title: R.string.localizable.position_size(),
            infoAction: #selector(introducePositionSize(_:)),
            showsActivityIndicator: false,
        )
        feeDescription = addDescription(
            title: R.string.localizable.fee(),
            infoAction: #selector(introduceTradingFee(_:)),
            showsActivityIndicator: false,
        )
        updateDescriptions(refreshValidation: false)
        
        var tags: [String: String] = [:]
        tags["source"] = UserOperationAnalytics.tradeSource?.rawValue
        reporter.report(event: .tradePerpsReducePositionStart, tags: tags)
    }
    
    override func inputAmount(_ amount: Decimal) {
        if amount == totalAmount, totalAmount > 0 {
            inputPercentage(1)
        } else {
            super.inputAmount(amount)
        }
    }
    
    override func updateDescriptions(refreshValidation: Bool) {
        let markPrice = positionViewModel.position.decimalMarkPrice
        var validationError: String?
        validatedQuantity = {
            let current = positionViewModel.decimalQuantity
            let quantityScale = marketViewModel.market.quantityScale
            guard quantityScale >= 0, current > 0, input.value > 0 else {
                return nil
            }
            var quantity: Decimal
            switch input.mode {
            case .byPercentage:
                if input.value > 1 {
                    return nil
                } else if input.value == 1 {
                    return current
                } else {
                    quantity = current * input.value
                }
            case .byAmount:
                guard markPrice > 0, input.value <= current * markPrice else {
                    return nil
                }
                quantity = input.value / markPrice
            }
            var roundedQuantity = Decimal()
            NSDecimalRound(&roundedQuantity, &quantity, quantityScale, .down)
            let minOrderValue = marketViewModel.market.decimalMinOrderValue
            if !(roundedQuantity >= 0 && roundedQuantity <= current) {
                return nil
            } else if roundedQuantity == current {
                return roundedQuantity
            } else if roundedQuantity == 0 || roundedQuantity * markPrice < minOrderValue {
                guard markPrice > 0 else {
                    return nil
                }
                let quantityStep = Decimal(sign: .plus, exponent: -quantityScale, significand: 1)
                var minimumQuantity = max(quantityStep, minOrderValue / markPrice)
                var roundedMinimumQuantity = Decimal()
                NSDecimalRound(&roundedMinimumQuantity, &minimumQuantity, quantityScale, .up)
                var minimumValue = roundedMinimumQuantity * markPrice
                var roundedMinimumValue = Decimal()
                NSDecimalRound(&roundedMinimumValue, &minimumValue, 2, .up)
                let minimum = CurrencyFormatter.localizedString(
                    from: roundedMinimumValue,
                    format: .precision,
                    sign: .never,
                    symbol: .dollarSign,
                )
                validationError = R.string.localizable.perps_minimum_order_size(minimum)
                return nil
            } else {
                return roundedQuantity
            }
        }()
        if let reducingQuantity = validatedQuantity {
            let remainingQuantity = positionViewModel.decimalQuantity - reducingQuantity
            let sizeBefore = CurrencyFormatter.localizedString(
                from: positionViewModel.decimalQuantity,
                format: .precision,
                sign: .never,
                symbol: .custom(marketViewModel.market.tokenSymbol),
            )
            let sizeAfter = CurrencyFormatter.localizedString(
                from: remainingQuantity,
                format: .precision,
                sign: .never,
                symbol: .custom(marketViewModel.market.tokenSymbol),
            ) + "(" + CurrencyFormatter.localizedString(
                from: remainingQuantity * markPrice,
                format: .fiatMoneyPretty,
                sign: .never,
                symbol: .dollarSign,
            ) + ")"
            sizeDescription.contentLabel.text = PerpPositionAdjustment.change(
                from: sizeBefore,
                to: sizeAfter,
            )
            let proportion = reducingQuantity / positionViewModel.decimalQuantity
            let pnl = positionViewModel.position.decimalUnrealizedPnL * proportion
            let marginPlusPnL = positionViewModel.decimalMargin * proportion + pnl
            marginDescription.contentLabel.attributedText = {
                let description = NSMutableAttributedString(
                    string: CurrencyFormatter.localizedString(
                        from: marginPlusPnL,
                        format: .fiatMoneyPretty,
                        sign: .never,
                        symbol: .dollarSign,
                    ) + "\n",
                    attributes: [.foregroundColor: R.color.text_secondary()!],
                )
                description.append(NSAttributedString(
                    string: R.string.localizable.perps_include_pnl() + " ",
                    attributes: [.foregroundColor: R.color.text_tertiary()!],
                ))
                description.append(NSAttributedString(
                    string: CurrencyFormatter.localizedString(
                        from: pnl,
                        format: .fiatMoneyPretty,
                        sign: .always,
                        symbol: .dollarSign,
                    ),
                    attributes: [.foregroundColor: positionViewModel.pnlColor.uiColor],
                ))
                return description
            }()
            if let amounts = positionViewModel.position.estimatedClosingAmounts(
                quantity: reducingQuantity,
                feeRate: marketViewModel.market.decimalFeeRate,
            ) {
                receivingDescription.contentLabel.text = CurrencyFormatter.localizedString(
                    from: amounts.receiving,
                    format: .fiatMoneyPretty,
                    sign: .whenNegative,
                    symbol: .dollarSign,
                )
                feeDescription.contentLabel.text = CurrencyFormatter.localizedString(
                    from: amounts.fee,
                    format: .fiatMoneyPretty,
                    sign: .whenNegative,
                    symbol: .dollarSign,
                )
                feeDescription.isHidden = false
            } else {
                receivingDescription.contentLabel.text = "-"
                feeDescription.contentLabel.text = "-"
                feeDescription.isHidden = true
            }
            confirmButton.isEnabled = hasValidQuantityScale
            showError(description: nil)
        } else {
            receivingDescription.contentLabel.text = "-"
            marginDescription.contentLabel.text = "-"
            sizeDescription.contentLabel.text = "-"
            feeDescription.contentLabel.text = "-"
            confirmButton.isEnabled = false
            if input.value != 0 {
                showError(description: validationError ?? R.string.localizable.perps_reduce_invalid_quantity())
            } else {
                showError(description: nil)
            }
        }
    }
    
    override func cancel(_ sender: Any) {
        super.cancel(sender)
        if isPartialReduction {
            reporter.report(event: .tradePerpsReducePositionCancel)
        }
    }
    
    override func reduce(_ sender: Any) {
        guard hasValidQuantityScale, let reducingQuantity = validatedQuantity else {
            return
        }
        let preview = ClosePerpetualPositionPreviewViewController(
            reducing: positionViewModel,
            quantity: reducingQuantity,
            canonicalFormatStyle: marketViewModel.market.canonicalQuantityFormatStyle,
            feeRate: marketViewModel.market.decimalFeeRate,
            onDismissAfterSuccess: { [weak self] in
                self?.presentingViewController?.dismiss(animated: true)
            },
        )
        if isPartialReduction {
            reporter.report(event: .tradePerpsReducePositionPreview)
        }
        valueTextField.resignFirstResponder()
        present(preview, animated: true)
    }
    
    @objc private func introduceMargin(_ sender: Any) {
        present(PopupAlertViewController.perpsMargin(), animated: true)
    }
    
    @objc private func introducePositionSize(_ sender: Any) {
        let manual = PerpsManual.viewController(initialPage: .size)
        present(manual, animated: true)
        reporter.report(
            event: .tradePerpsGuide,
            tags: ["source": "perps_close_position_size"]
        )
    }
    
    @objc private func introduceTradingFee(_ sender: Any) {
        let manual = PerpsManual.viewController(initialPage: .tradingFee)
        present(manual, animated: true)
        reporter.report(
            event: .tradePerpsGuide,
            tags: ["source": "perps_close_position_fee"]
        )
    }
    
    private func showError(description: String?) {
        let color = description == nil ? R.color.text()! : R.color.market_red()!
        updateInputColor(color)
        showError(description: description, color: color)
    }
    
}
