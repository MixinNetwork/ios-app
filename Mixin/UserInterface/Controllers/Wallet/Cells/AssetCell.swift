import UIKit
import MixinClient

class AssetCell: ModernSelectedBackgroundCell {
    
    static let height: CGFloat = 74
    static let symbolAttributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.scaledFont(ofSize: 12, weight: .medium),
        .foregroundColor: UIColor.text
    ]
    
    @IBOutlet weak var assetIconView: BadgeIconView!
    @IBOutlet weak var titleStackView: UIStackView!
    @IBOutlet weak var maliciousWarningImageView: UIImageView!
    @IBOutlet weak var balanceLabel: InsetLabel!
    @IBOutlet weak var symbolLabel: InsetLabel!
    @IBOutlet weak var changeLabel: MarketColoredLabel!
    @IBOutlet weak var fiatMoneyPriceLabel: UILabel!
    @IBOutlet weak var fiatMoneyBalanceLabel: UILabel!
    @IBOutlet weak var noFiatMoneyPriceIndicatorLabel: UILabel!
    
    override func awakeFromNib() {
        super.awakeFromNib()
        titleStackView.setCustomSpacing(4, after: maliciousWarningImageView)
        balanceLabel.contentInset = UIEdgeInsets(top: 1, left: 0, bottom: 0, right: 0)
        symbolLabel.contentInset = UIEdgeInsets(top: 1, left: 0, bottom: 3, right: 0)
        changeLabel.contentInset = UIEdgeInsets(top: 1, left: 0, bottom: 4, right: 0)
        balanceLabel.setFont(scaledFor: .condensed(size: 20), adjustForContentSize: true)
    }
    
    override func prepareForReuse() {
        super.prepareForReuse()
        assetIconView.prepareForReuse()
    }
    
    func render(token: MixinTokenItem, attributedSymbol: NSAttributedString?, currency: FiatCurrency) {
        assetIconView.setIcon(token: token)
        maliciousWarningImageView.isHidden = !token.isMalicious
        balanceLabel.text = if token.decimalBalance.isZero {
            0.formatted(.number.precision(.fractionLength(2)))
        } else {
            CurrencyFormatter.localizedString(
                from: token.decimalBalance,
                format: .precision,
                sign: .never
            )
        }
        if let attributedSymbol = attributedSymbol {
            symbolLabel.attributedText = attributedSymbol
        } else {
            symbolLabel.attributedText = NSAttributedString(
                string: token.symbol,
                attributes: AssetCell.symbolAttributes
            )
        }
        if token.decimalUSDPrice > 0 {
            changeLabel.text = token.localizedUSDChange
            changeLabel.marketColor = .byValue(token.decimalUSDChange)
            fiatMoneyPriceLabel.text = token.localizeFiatMoneyPrice(currency: currency)
            changeLabel.alpha = 1
            fiatMoneyPriceLabel.alpha = 1
            noFiatMoneyPriceIndicatorLabel.alpha = 0
        } else {
            changeLabel.text = R.string.localizable.na() // Just for layout guidance
            fiatMoneyPriceLabel.text = nil
            changeLabel.alpha = 0
            fiatMoneyPriceLabel.alpha = 0
            noFiatMoneyPriceIndicatorLabel.alpha = 1
        }
        fiatMoneyBalanceLabel.text = token.estimateFiatMoneyBalance(currency: currency)
    }
    
    func render(web3Token token: Web3TokenItem, currency: FiatCurrency) {
        assetIconView.setIcon(web3Token: token)
        maliciousWarningImageView.isHidden = !token.isMalicious
        balanceLabel.text = if token.decimalBalance.isZero {
            0.formatted(.number.precision(.fractionLength(2)))
        } else {
            CurrencyFormatter.localizedString(
                from: token.decimalBalance,
                format: .precision,
                sign: .never
            )
        }
        symbolLabel.attributedText = NSAttributedString(
            string: token.symbol,
            attributes: AssetCell.symbolAttributes
        )
        if token.decimalUSDPrice > 0 {
            changeLabel.text = token.localizedUSDChange
            changeLabel.marketColor = .byValue(token.decimalUSDChange)
            fiatMoneyPriceLabel.text = token.localizeFiatMoneyPrice(currency: currency)
            changeLabel.alpha = 1
            fiatMoneyPriceLabel.alpha = 1
            noFiatMoneyPriceIndicatorLabel.alpha = 0
        } else {
            changeLabel.text = R.string.localizable.na() // Just for layout guidance
            fiatMoneyPriceLabel.text = nil
            changeLabel.alpha = 0
            fiatMoneyPriceLabel.alpha = 0
            noFiatMoneyPriceIndicatorLabel.alpha = 1
        }
        fiatMoneyBalanceLabel.text = token.estimateFiatMoneyBalance(currency: currency)
    }
    
}
