import UIKit

final class MarketIndicatorCell: UICollectionViewCell {
    
    @IBOutlet weak var sentimentView: UIView!
    @IBOutlet weak var statisticsView: UIView!
    @IBOutlet weak var dominanceView: UIView!
    
    @IBOutlet weak var sentimentTitleLabel: UILabel!
    @IBOutlet weak var sentimentLevelLabel: UILabel!
    @IBOutlet weak var sentimentValueLabel: UILabel!
    @IBOutlet weak var sentimentGaugeView: MarketSentimentGaugeView!
    
    @IBOutlet weak var marketCapTitleLabel: UILabel!
    @IBOutlet weak var marketCapContentLabel: UILabel!
    @IBOutlet weak var marketCapChangeLabel: MarketColoredLabel!
    
    @IBOutlet weak var volumeTitleLabel: UILabel!
    @IBOutlet weak var volumeContentLabel: UILabel!
    @IBOutlet weak var volumeChangeLabel: MarketColoredLabel!
    
    @IBOutlet weak var btcDominanceTitleLabel: UILabel!
    @IBOutlet weak var btcDominanceContentLabel: UILabel!
    @IBOutlet weak var btcDominanceChartView: UIView!
    @IBOutlet weak var btcProportionView: UIView!
    @IBOutlet weak var btcPercentageTitleLabel: UILabel!
    @IBOutlet weak var btcPercentageContentLabel: UILabel!
    @IBOutlet weak var otherPercentageTitleLabel: UILabel!
    @IBOutlet weak var otherPercentageContentLabel: UILabel!
    
    @IBOutlet var tokenSampleViews: [UIView]!
    
    override func awakeFromNib() {
        super.awakeFromNib()
        sentimentView.layer.borderWidth = 1
        sentimentView.layer.cornerRadius = 8
        sentimentView.layer.masksToBounds = true
        statisticsView.layer.borderWidth = 1
        statisticsView.layer.cornerRadius = 8
        statisticsView.layer.masksToBounds = true
        dominanceView.layer.borderWidth = 1
        dominanceView.layer.cornerRadius = 8
        dominanceView.layer.masksToBounds = true
        updateBorderColors()
        
        sentimentTitleLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        sentimentValueLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        sentimentTitleLabel.text = R.string.localizable.market_sentiment()
        
        marketCapTitleLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        marketCapChangeLabel.setFont(
            scaledFor: .systemFont(ofSize: 14, weight: .medium),
            adjustForContentSize: true
        )
        volumeTitleLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        volumeChangeLabel.setFont(
            scaledFor: .systemFont(ofSize: 14, weight: .medium),
            adjustForContentSize: true
        )
        btcDominanceTitleLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        marketCapTitleLabel.text = R.string.localizable.global_market_cap()
        volumeTitleLabel.text = R.string.localizable.volume_24h()
        btcDominanceTitleLabel.text = R.string.localizable.bitcoin_dominance()
        btcDominanceChartView.layer.cornerRadius = 2
        btcDominanceChartView.layer.masksToBounds = true
        otherPercentageTitleLabel.text = R.string.localizable.other().uppercased()
        for view in tokenSampleViews {
            view.layer.cornerRadius = 2
            view.layer.masksToBounds = true
        }
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            updateBorderColors()
        }
    }
    
    func load(indicator: MarketIndicator) {
        if let sentiment = indicator.sentiment {
            sentimentView.isHidden = false
            sentimentLevelLabel.text = sentiment.title
            sentimentLevelLabel.textColor = sentiment.color
            sentimentValueLabel.text = String(sentiment.value)
            sentimentGaugeView.value = sentiment.value
        } else {
            sentimentView.isHidden = true
        }
        marketCapContentLabel.text = indicator.marketCap
        marketCapChangeLabel.text = indicator.marketCapChange
        marketCapChangeLabel.marketColor = indicator.marketCapColor
        volumeContentLabel.text = indicator.volume
        volumeChangeLabel.text = indicator.volumeChange
        volumeChangeLabel.marketColor = indicator.volumeColor
        btcDominanceContentLabel.text = indicator.btcPercentageString
        btcProportionView.snp.remakeConstraints { make in
            make.width.equalToSuperview().multipliedBy(indicator.btcPercentage)
        }
        btcPercentageContentLabel.text = indicator.btcPercentageString
        otherPercentageContentLabel.text = indicator.otherPercentageString
    }
    
    private func updateBorderColors() {
        let borderColor = R.color.line()!.resolvedColor(with: traitCollection).cgColor
        sentimentView.layer.borderColor = borderColor
        statisticsView.layer.borderColor = borderColor
        dominanceView.layer.borderColor = borderColor
    }
    
}
