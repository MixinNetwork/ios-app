import UIKit

final class MarketIndicatorCell: UICollectionViewCell {
    
    @IBOutlet weak var topView: UIView!
    @IBOutlet weak var bottomView: UIView!
    @IBOutlet weak var topViewTopConstraint: NSLayoutConstraint!
    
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
    
    private weak var sentimentView: UIView!
    private weak var sentimentLevelLabel: UILabel!
    private weak var sentimentValueLabel: UILabel!
    private weak var sentimentGaugeView: MarketSentimentGaugeView!
    
    private var sentimentToTopViewConstraint: NSLayoutConstraint!
    
    override func awakeFromNib() {
        super.awakeFromNib()
        let sentimentView = UIView()
        sentimentView.backgroundColor = R.color.background()
        sentimentView.layer.borderWidth = 1
        sentimentView.layer.cornerRadius = 8
        sentimentView.layer.masksToBounds = true
        sentimentView.isHidden = true
        contentView.addSubview(sentimentView)
        sentimentView.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview()
        }
        self.sentimentView = sentimentView
        
        let sentimentTitleLabel = UILabel()
        sentimentTitleLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        sentimentTitleLabel.textColor = R.color.text_tertiary()
        sentimentTitleLabel.text = R.string.localizable.market_sentiment()
        
        let sentimentLevelLabel = UILabel()
        sentimentLevelLabel.font = .systemFont(ofSize: 22, weight: .medium)
        sentimentLevelLabel.adjustsFontSizeToFitWidth = true
        sentimentLevelLabel.minimumScaleFactor = 0.8
        self.sentimentLevelLabel = sentimentLevelLabel
        
        let sentimentValueLabel = UILabel()
        sentimentValueLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        sentimentValueLabel.textColor = R.color.text_tertiary()
        self.sentimentValueLabel = sentimentValueLabel
        
        let textStackView = UIStackView(arrangedSubviews: [
            sentimentTitleLabel,
            sentimentLevelLabel,
            sentimentValueLabel,
        ])
        textStackView.axis = .vertical
        textStackView.spacing = 8
        textStackView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        let gaugeView = MarketSentimentGaugeView()
        self.sentimentGaugeView = gaugeView
        
        sentimentView.addSubview(textStackView)
        sentimentView.addSubview(gaugeView)
        textStackView.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(20)
            make.bottom.equalToSuperview().offset(-20)
            make.leading.equalToSuperview().offset(20)
            make.trailing.lessThanOrEqualTo(gaugeView.snp.leading).offset(-12)
        }
        gaugeView.snp.makeConstraints { make in
            make.width.equalTo(84)
            make.height.equalTo(52)
            make.top.equalToSuperview().offset(24)
            make.trailing.equalToSuperview().offset(-20)
        }
        
        sentimentToTopViewConstraint = topView.topAnchor.constraint(
            equalTo: sentimentView.bottomAnchor,
            constant: 10
        )
        
        topView.layer.borderWidth = 1
        topView.layer.cornerRadius = 8
        topView.layer.masksToBounds = true
        bottomView.layer.borderWidth = 1
        bottomView.layer.cornerRadius = 8
        bottomView.layer.masksToBounds = true
        updateBorderColors()
        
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
            topViewTopConstraint.isActive = false
            sentimentToTopViewConstraint.isActive = true
            sentimentLevelLabel.text = sentiment.level.title
            sentimentLevelLabel.textColor = sentiment.level.color
            sentimentValueLabel.text = String(sentiment.value)
            sentimentGaugeView.value = sentiment.value
        } else {
            sentimentView.isHidden = true
            sentimentToTopViewConstraint.isActive = false
            topViewTopConstraint.isActive = true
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
        topView.layer.borderColor = borderColor
        bottomView.layer.borderColor = borderColor
    }
    
}

private final class MarketSentimentGaugeView: UIView {
    
    var value: Int = 0 {
        didSet {
            if value != oldValue {
                updateLayers()
            }
        }
    }
    
    private let trackLayer = CAShapeLayer()
    private let activeGradientLayer = CAGradientLayer()
    private let activeMaskLayer = CAShapeLayer()
    private let needleLayer = CAShapeLayer()
    private let pivotRingLayer = CAShapeLayer()
    private let pivotDotLayer = CAShapeLayer()
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        
        activeGradientLayer.type = .conic
        activeGradientLayer.mask = activeMaskLayer
        
        layer.addSublayer(trackLayer)
        layer.addSublayer(activeGradientLayer)
        layer.addSublayer(needleLayer)
        layer.addSublayer(pivotRingLayer)
        layer.addSublayer(pivotDotLayer)
        
        updateColors()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        updateLayers()
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            updateColors()
        }
    }
    
    private func updateColors() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let trackColor = isDark
            ? UIColor(displayP3RgbValue: 0x52575E)
            : UIColor(displayP3RgbValue: 0xBCBEC3)
        let needleColor = UIColor(displayP3RgbValue: 0xB8BDC7)
        let ringColor = (R.color.background() ?? .systemBackground).resolvedColor(with: traitCollection)
        
        trackLayer.fillColor = trackColor.cgColor
        needleLayer.fillColor = needleColor.cgColor
        pivotRingLayer.fillColor = ringColor.cgColor
        pivotDotLayer.fillColor = needleColor.cgColor
        
        activeGradientLayer.colors = [
            UIColor(displayP3RgbValue: 0xDB4444).cgColor,
            UIColor(displayP3RgbValue: 0xE88D02).cgColor,
            UIColor(displayP3RgbValue: 0xF4D22B).cgColor,
            UIColor(displayP3RgbValue: 0x8ACC00).cgColor,
            UIColor(displayP3RgbValue: 0x15C983).cgColor,
            UIColor(displayP3RgbValue: 0x15C983).cgColor,
            UIColor(displayP3RgbValue: 0xDB4444).cgColor,
        ]
    }
    
    private func updateLayers() {
        guard bounds.width > 0, bounds.height > 0 else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        
        let scale = min(bounds.width / 84, bounds.height / 52)
        let offsetX = (bounds.width - 84 * scale) / 2
        let offsetY = (bounds.height - 52 * scale) / 2
        
        let cx = offsetX + 42 * scale
        let cy = offsetY + 42.42 * scale
        let outerRadius = 42 * scale
        let innerRadius = 32.79 * scale
        let midRadius = (outerRadius + innerRadius) / 2
        let cornerRadius = 2.0 * scale
        
        let startDeg: CGFloat = 167.32
        let totalSweepDeg: CGFloat = 205.22
        let endDeg = startDeg + totalSweepDeg
        let gapDeg: CGFloat = 2.4
        let clamped = min(max(value, 0), 100)
        let progress = CGFloat(clamped) / 100
        let splitDeg = startDeg + totalSweepDeg * progress
        let sweepFraction = Double(totalSweepDeg / 360)
        
        let startRad = startDeg * .pi / 180
        let diameter = outerRadius * 2
        activeGradientLayer.frame = CGRect(
            x: cx - outerRadius,
            y: cy - outerRadius,
            width: diameter,
            height: diameter
        )
        activeGradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        activeGradientLayer.endPoint = CGPoint(
            x: 0.5 + 0.5 * cos(startRad),
            y: 0.5 + 0.5 * sin(startRad)
        )
        activeGradientLayer.locations = [
            0.0,
            NSNumber(value: 0.30 * sweepFraction),
            NSNumber(value: 0.55 * sweepFraction),
            NSNumber(value: 0.75 * sweepFraction),
            NSNumber(value: sweepFraction),
            0.85,
            1.0,
        ]
        activeMaskLayer.frame = activeGradientLayer.bounds
        
        trackLayer.frame = bounds
        needleLayer.frame = bounds
        pivotRingLayer.frame = bounds
        pivotDotLayer.frame = bounds
        
        if clamped <= 0 {
            activeMaskLayer.path = nil
            trackLayer.path = roundedAnnularSectorPath(
                center: CGPoint(x: cx, y: cy),
                innerRadius: innerRadius,
                outerRadius: outerRadius,
                startDeg: startDeg,
                sweepDeg: totalSweepDeg,
                cornerRadius: cornerRadius
            )
        } else if clamped >= 100 {
            trackLayer.path = nil
            activeMaskLayer.path = roundedAnnularSectorPath(
                center: CGPoint(x: outerRadius, y: outerRadius),
                innerRadius: innerRadius,
                outerRadius: outerRadius,
                startDeg: startDeg,
                sweepDeg: totalSweepDeg,
                cornerRadius: cornerRadius
            )
        } else {
            let activeSweep = (splitDeg - gapDeg / 2) - startDeg
            activeMaskLayer.path = activeSweep > 1
                ? roundedAnnularSectorPath(
                    center: CGPoint(x: outerRadius, y: outerRadius),
                    innerRadius: innerRadius,
                    outerRadius: outerRadius,
                    startDeg: startDeg,
                    sweepDeg: activeSweep,
                    cornerRadius: cornerRadius
                )
                : nil
            let trackStart = splitDeg + gapDeg / 2
            let trackSweep = endDeg - trackStart
            trackLayer.path = trackSweep > 1
                ? roundedAnnularSectorPath(
                    center: CGPoint(x: cx, y: cy),
                    innerRadius: innerRadius,
                    outerRadius: outerRadius,
                    startDeg: trackStart,
                    sweepDeg: trackSweep,
                    cornerRadius: cornerRadius
                )
                : nil
        }
        
        let pivot = CGPoint(x: cx, y: offsetY + 48.13 * scale)
        let splitRad = splitDeg * .pi / 180
        let targetX = cx + midRadius * cos(splitRad)
        let targetY = cy + midRadius * sin(splitRad)
        let needleAngle = atan2(targetY - pivot.y, targetX - pivot.x)
        let needleLength = 27.64 * scale
        let baseHalfWidth = 2.47 * scale
        
        let tip = CGPoint(
            x: pivot.x + needleLength * cos(needleAngle),
            y: pivot.y + needleLength * sin(needleAngle)
        )
        let perpAngle = needleAngle + .pi / 2
        let dx = baseHalfWidth * cos(perpAngle)
        let dy = baseHalfWidth * sin(perpAngle)
        
        let needlePath = UIBezierPath()
        needlePath.move(to: CGPoint(x: pivot.x - dx, y: pivot.y - dy))
        needlePath.addLine(to: tip)
        needlePath.addLine(to: CGPoint(x: pivot.x + dx, y: pivot.y + dy))
        needlePath.close()
        needleLayer.path = needlePath.cgPath
        
        let ringRadius = 5.0 * scale
        pivotRingLayer.path = UIBezierPath(
            ovalIn: CGRect(
                x: pivot.x - ringRadius,
                y: pivot.y - ringRadius,
                width: ringRadius * 2,
                height: ringRadius * 2
            )
        ).cgPath
        
        let dotRadius = 3.0 * scale
        pivotDotLayer.path = UIBezierPath(
            ovalIn: CGRect(
                x: pivot.x - dotRadius,
                y: pivot.y - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            )
        ).cgPath
        
        CATransaction.commit()
    }
    
    private func roundedAnnularSectorPath(
        center: CGPoint,
        innerRadius: CGFloat,
        outerRadius: CGFloat,
        startDeg: CGFloat,
        sweepDeg: CGFloat,
        cornerRadius: CGFloat
    ) -> CGPath {
        guard sweepDeg > 0.1 else {
            return CGMutablePath()
        }
        let endDeg = startDeg + sweepDeg
        var cr = min(cornerRadius, (outerRadius - innerRadius) * 0.45)
        let radToDeg = 180 / CGFloat.pi
        let maxDelta = max((cr / outerRadius) * radToDeg, (cr / innerRadius) * radToDeg)
        if sweepDeg < maxDelta * 2.5 {
            cr *= sweepDeg / (maxDelta * 2.5)
        }
        let outerDelta = (cr / outerRadius) * radToDeg
        let innerDelta = (cr / innerRadius) * radToDeg
        
        func point(deg: CGFloat, radius: CGFloat) -> CGPoint {
            let rad = deg * .pi / 180
            return CGPoint(
                x: center.x + radius * cos(rad),
                y: center.y + radius * sin(rad)
            )
        }
        
        let path = UIBezierPath()
        path.move(to: point(deg: startDeg, radius: outerRadius - cr))
        path.addQuadCurve(
            to: point(deg: startDeg + outerDelta, radius: outerRadius),
            controlPoint: point(deg: startDeg, radius: outerRadius)
        )
        path.addArc(
            withCenter: center,
            radius: outerRadius,
            startAngle: (startDeg + outerDelta) * .pi / 180,
            endAngle: (endDeg - outerDelta) * .pi / 180,
            clockwise: true
        )
        path.addQuadCurve(
            to: point(deg: endDeg, radius: outerRadius - cr),
            controlPoint: point(deg: endDeg, radius: outerRadius)
        )
        path.addLine(to: point(deg: endDeg, radius: innerRadius + cr))
        path.addQuadCurve(
            to: point(deg: endDeg - innerDelta, radius: innerRadius),
            controlPoint: point(deg: endDeg, radius: innerRadius)
        )
        path.addArc(
            withCenter: center,
            radius: innerRadius,
            startAngle: (endDeg - innerDelta) * .pi / 180,
            endAngle: (startDeg + innerDelta) * .pi / 180,
            clockwise: false
        )
        path.addQuadCurve(
            to: point(deg: startDeg, radius: innerRadius + cr),
            controlPoint: point(deg: startDeg, radius: innerRadius)
        )
        path.close()
        return path.cgPath
    }
    
}
