import UIKit
import MixinServices

enum WalletBalanceTimeFormatter {
    
    private static let tickHourFormatter = makeFormatter(template: "HHmm")
    private static let tickDayFormatter = makeFormatter(template: "MMdd")
    private static let tickMonthFormatter = makeFormatter(template: "yyMM")
    private static let scrubShortFormatter = makeFormatter(template: "MMMdHHmm")
    private static let scrubDateFormatter = makeFormatter(template: "yMMMd")
    
    static func tickLabel(timestampMilliseconds: Int64, range: BalanceHistoryRange) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestampMilliseconds) / Double(MSEC_PER_SEC))
        let formatter: DateFormatter = switch range {
        case .day:
            tickHourFormatter
        case .week, .month:
            tickDayFormatter
        case .year, .all:
            tickMonthFormatter
        }
        return formatter.string(from: date)
    }
    
    static func scrubLabel(timestampMilliseconds: Int64, range: BalanceHistoryRange) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestampMilliseconds) / Double(MSEC_PER_SEC))
        let formatter: DateFormatter = switch range {
        case .day, .week:
            scrubShortFormatter
        case .month, .year, .all:
            scrubDateFormatter
        }
        return formatter.string(from: date)
    }
    
    private static func makeFormatter(template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }
    
}

final class WalletBalanceSparklineView: UIView {
    
    private static let leftFadeWidth: CGFloat = 19
    private static let verticalInset: CGFloat = 2
    
    private let contentContainerLayer = CALayer()
    private let fillGradientLayer = CAGradientLayer()
    private let fillMaskLayer = CAShapeLayer()
    private let lineLayer = CAShapeLayer()
    private let horizontalFadeMaskLayer = CAGradientLayer()
    
    private var values: [Double] = []
    private var isRising = true
    private var lastLayoutBounds: CGRect = .zero
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        
        horizontalFadeMaskLayer.startPoint = CGPoint(x: 0, y: 0.5)
        horizontalFadeMaskLayer.endPoint = CGPoint(x: 1, y: 0.5)
        horizontalFadeMaskLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.white.cgColor,
            UIColor.white.cgColor,
        ]
        contentContainerLayer.mask = horizontalFadeMaskLayer
        layer.addSublayer(contentContainerLayer)
        
        fillGradientLayer.startPoint = CGPoint(x: 0.5, y: 0)
        fillGradientLayer.endPoint = CGPoint(x: 0.5, y: 1)
        fillGradientLayer.mask = fillMaskLayer
        contentContainerLayer.addSublayer(fillGradientLayer)
        
        lineLayer.fillColor = UIColor.clear.cgColor
        lineLayer.lineWidth = 2
        lineLayer.lineCap = .round
        lineLayer.lineJoin = .round
        contentContainerLayer.addSublayer(lineLayer)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds != lastLayoutBounds {
            lastLayoutBounds = bounds
            redraw()
        }
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            redraw()
        }
    }
    
    func update(values: [Double], isRising: Bool) {
        let hasPositiveValues = values.count >= 2 && values.contains(where: { $0 > 0 })
        self.values = hasPositiveValues ? values : []
        self.isRising = isRising
        isHidden = !hasPositiveValues
        redraw()
    }
    
    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        
        contentContainerLayer.frame = bounds
        fillGradientLayer.frame = bounds
        fillMaskLayer.frame = bounds
        lineLayer.frame = bounds
        horizontalFadeMaskLayer.frame = bounds
        
        guard values.count >= 2, bounds.width > 0, bounds.height > 0 else {
            lineLayer.path = nil
            fillMaskLayer.path = nil
            return
        }
        
        let fadeFraction = NSNumber(value: min(1.0, Double(Self.leftFadeWidth / bounds.width)))
        horizontalFadeMaskLayer.locations = [0, fadeFraction, 1]
        
        let minValue = values.min() ?? 0
        let maxValue = values.max() ?? 0
        let span = maxValue - minValue
        let usableHeight = max(bounds.height - Self.verticalInset * 2, 1)
        
        var drawingPoints: [CGPoint] = []
        drawingPoints.reserveCapacity(values.count)
        for (index, value) in values.enumerated() {
            let x = CGFloat(index) * bounds.width / CGFloat(values.count - 1)
            let y: CGFloat = if span > 0 {
                Self.verticalInset + CGFloat(1 - (value - minValue) / span) * usableHeight
            } else {
                bounds.midY
            }
            drawingPoints.append(CGPoint(x: x, y: y))
        }
        
        let linePath = CGMutablePath()
        linePath.move(to: drawingPoints[0])
        for point in drawingPoints.dropFirst() {
            linePath.addLine(to: point)
        }
        lineLayer.path = linePath
        
        if let fillPath = linePath.mutableCopy() {
            fillPath.addLine(to: CGPoint(x: bounds.width, y: bounds.height))
            fillPath.addLine(to: CGPoint(x: 0, y: bounds.height))
            fillPath.closeSubpath()
            fillMaskLayer.path = fillPath
        } else {
            fillMaskLayer.path = nil
        }
        
        let baseColor = (isRising ? MarketColor.rising : MarketColor.falling)
            .uiColor
            .resolvedColor(with: traitCollection)
        lineLayer.strokeColor = baseColor.cgColor
        fillGradientLayer.colors = [
            baseColor.withAlphaComponent(0.2).cgColor,
            baseColor.withAlphaComponent(0).cgColor,
        ]
    }
    
}

private final class BalanceChartScrubController: NSObject, UIGestureRecognizerDelegate {
    
    var highlightedIndex: Int?
    
    private let onHighlightIndexChanged: (Int?) -> Void
    private let feedbackGenerator = UISelectionFeedbackGenerator()
    private let cursorLineLayer = CAShapeLayer()
    private let markerDotLayer = CALayer()
    
    private weak var hostView: UIView?
    private weak var panRecognizer: UIPanGestureRecognizer?
    private weak var longPressRecognizer: UILongPressGestureRecognizer?
    private weak var scrubTimeLabel: UILabel?
    
    private var pointCount = 0
    private var plotFrame: CGRect = .zero
    private var usesSlotMapping = false
    
    init(onHighlightIndexChanged: @escaping (Int?) -> Void) {
        self.onHighlightIndexChanged = onHighlightIndexChanged
        super.init()
    }
    
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panRecognizer, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
            return true
        }
        let velocity = pan.velocity(in: hostView)
        return abs(velocity.x) > abs(velocity.y)
    }
    
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer,
    ) -> Bool {
        false
    }
    
    func attach(to view: UIView) {
        hostView = view
        
        cursorLineLayer.fillColor = UIColor.clear.cgColor
        cursorLineLayer.lineWidth = 1
        cursorLineLayer.lineDashPattern = [3, 3]
        cursorLineLayer.isHidden = true
        view.layer.addSublayer(cursorLineLayer)
        
        markerDotLayer.frame.size = CGSize(width: 8, height: 8)
        markerDotLayer.cornerRadius = 4
        markerDotLayer.borderWidth = 2
        markerDotLayer.isHidden = true
        view.layer.addSublayer(markerDotLayer)
        
        let timeLabel = UILabel()
        timeLabel.font = .systemFont(ofSize: 12, weight: .regular)
        timeLabel.textColor = R.color.text_tertiary()
        timeLabel.isHidden = true
        timeLabel.isUserInteractionEnabled = false
        view.addSubview(timeLabel)
        scrubTimeLabel = timeLabel
        
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleScrubGesture(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        view.addGestureRecognizer(pan)
        panRecognizer = pan
        
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleScrubGesture(_:)))
        longPress.minimumPressDuration = 0.25
        longPress.delegate = self
        view.addGestureRecognizer(longPress)
        longPressRecognizer = longPress
    }
    
    func updatePlot(pointCount: Int, plotFrame: CGRect, usesSlotMapping: Bool) {
        self.pointCount = pointCount
        self.plotFrame = plotFrame
        self.usesSlotMapping = usesSlotMapping
    }
    
    func resetHighlight() {
        guard highlightedIndex != nil else {
            return
        }
        highlightedIndex = nil
        onHighlightIndexChanged(nil)
    }
    
    func updateOverlay(
        point: CGPoint?,
        timeText: String?,
        accentColor: UIColor,
        traitCollection: UITraitCollection,
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        
        guard let hostView, let point else {
            cursorLineLayer.isHidden = true
            markerDotLayer.isHidden = true
            scrubTimeLabel?.isHidden = true
            return
        }
        
        let guideColor = (R.color.text_quaternary() ?? .tertiaryLabel).resolvedColor(with: traitCollection)
        let linePath = CGMutablePath()
        linePath.move(to: CGPoint(x: point.x, y: plotFrame.minY))
        linePath.addLine(to: CGPoint(x: point.x, y: hostView.bounds.height))
        cursorLineLayer.frame = hostView.bounds
        cursorLineLayer.path = linePath
        cursorLineLayer.strokeColor = guideColor.cgColor
        cursorLineLayer.isHidden = false
        
        markerDotLayer.backgroundColor = accentColor.resolvedColor(with: traitCollection).cgColor
        markerDotLayer.borderColor = (R.color.background() ?? .systemBackground)
            .resolvedColor(with: traitCollection)
            .cgColor
        markerDotLayer.position = point
        markerDotLayer.isHidden = false
        
        if let scrubTimeLabel, let timeText {
            scrubTimeLabel.text = timeText
            scrubTimeLabel.sizeToFit()
            let labelSize = scrubTimeLabel.bounds.size
            let minX: CGFloat = 0
            let maxX = max(hostView.bounds.width - labelSize.width, 0)
            let clampedX = min(max(point.x - labelSize.width / 2, minX), maxX)
            let y = max(0, plotFrame.minY - 4 - labelSize.height)
            scrubTimeLabel.frame = CGRect(origin: CGPoint(x: clampedX, y: y), size: labelSize)
            scrubTimeLabel.isHidden = false
        } else {
            scrubTimeLabel?.isHidden = true
        }
    }
    
    @objc private func handleScrubGesture(_ recognizer: UIGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed:
            if recognizer.state == .began {
                feedbackGenerator.prepare()
            }
            guard let hostView, pointCount > 0, plotFrame.width > 0 else {
                return
            }
            let x = recognizer.location(in: hostView).x
            let nextIndex: Int
            if pointCount == 1 {
                nextIndex = 0
            } else if usesSlotMapping {
                let fraction = (x - plotFrame.minX) / plotFrame.width
                nextIndex = min(max(Int(floor(fraction * CGFloat(pointCount))), 0), pointCount - 1)
            } else {
                let fraction = (x - plotFrame.minX) / plotFrame.width
                nextIndex = min(max(Int(round(fraction * CGFloat(pointCount - 1))), 0), pointCount - 1)
            }
            if highlightedIndex != nextIndex {
                highlightedIndex = nextIndex
                feedbackGenerator.selectionChanged()
                onHighlightIndexChanged(nextIndex)
            }
        case .ended, .cancelled, .failed:
            if highlightedIndex != nil {
                highlightedIndex = nil
                onHighlightIndexChanged(nil)
            }
        case .possible:
            break
        @unknown default:
            break
        }
    }
    
}

final class WalletBalanceLineChartView: UIView {
    
    private static let labelHeight: CGFloat = 24
    private static let extremumDotSize: CGFloat = 10
    private static let extremumLabelGap: CGFloat = 2
    
    var onHighlightIndexChanged: ((Int?) -> Void)?
    
    private let fillGradientLayer = CAGradientLayer()
    private let fillMaskLayer = CAShapeLayer()
    private let lineLayer = CAShapeLayer()
    private let maximumDotLayer = CALayer()
    private let minimumDotLayer = CALayer()
    
    private lazy var scrubController = BalanceChartScrubController { [weak self] index in
        self?.redraw()
        self?.onHighlightIndexChanged?(index)
    }
    
    private weak var maximumLabel: UILabel?
    private weak var minimumLabel: UILabel?
    private var points: [BalanceHistoryPoint] = []
    private var range: BalanceHistoryRange = .week
    private var isRising = true
    private var lastLayoutBounds: CGRect = .zero
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        
        fillGradientLayer.startPoint = CGPoint(x: 0.5, y: 0)
        fillGradientLayer.endPoint = CGPoint(x: 0.5, y: 1)
        fillGradientLayer.mask = fillMaskLayer
        layer.addSublayer(fillGradientLayer)
        
        lineLayer.fillColor = UIColor.clear.cgColor
        lineLayer.lineWidth = 1.5
        lineLayer.lineCap = .round
        lineLayer.lineJoin = .round
        layer.addSublayer(lineLayer)
        
        for dotLayer in [maximumDotLayer, minimumDotLayer] {
            dotLayer.frame.size = CGSize(width: Self.extremumDotSize, height: Self.extremumDotSize)
            dotLayer.cornerRadius = Self.extremumDotSize / 2
            dotLayer.borderWidth = 2
            dotLayer.isHidden = true
            layer.addSublayer(dotLayer)
        }
        
        let maximumLabel = UILabel()
        let minimumLabel = UILabel()
        for label in [maximumLabel, minimumLabel] {
            label.font = .systemFont(ofSize: 12)
            label.adjustsFontSizeToFitWidth = true
            label.isHidden = true
            addSubview(label)
        }
        self.maximumLabel = maximumLabel
        self.minimumLabel = minimumLabel
        scrubController.attach(to: self)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds != lastLayoutBounds {
            lastLayoutBounds = bounds
            redraw()
        }
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            redraw()
        }
    }
    
    func update(points: [BalanceHistoryPoint], range: BalanceHistoryRange, isRising: Bool) {
        let hasRenderableValues = points.count >= 2 && points.contains(where: { $0.valueUSD > 0 })
        self.points = hasRenderableValues ? points : []
        self.range = range
        self.isRising = isRising
        isUserInteractionEnabled = hasRenderableValues
        scrubController.resetHighlight()
        redraw()
    }
    
    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        
        maximumLabel?.isHidden = true
        minimumLabel?.isHidden = true
        maximumDotLayer.isHidden = true
        minimumDotLayer.isHidden = true
        let dotRadius = Self.extremumDotSize / 2
        let plotFrame = bounds.insetBy(dx: dotRadius, dy: Self.labelHeight)
        fillGradientLayer.frame = bounds
        fillMaskLayer.frame = bounds
        lineLayer.frame = bounds
        scrubController.updatePlot(pointCount: points.count, plotFrame: plotFrame, usesSlotMapping: false)
        
        let baseColor = (isRising ? MarketColor.rising : MarketColor.falling)
            .uiColor
            .resolvedColor(with: traitCollection)
        
        guard points.count >= 2, plotFrame.width > 0, plotFrame.height > 0 else {
            lineLayer.path = nil
            fillMaskLayer.path = nil
            scrubController.updateOverlay(
                point: nil,
                timeText: nil,
                accentColor: baseColor,
                traitCollection: traitCollection,
            )
            return
        }
        
        let values = points.map { ($0.valueUSD as NSDecimalNumber).doubleValue }
        let minValue = values.min() ?? 0
        let maxValue = values.max() ?? 0
        let span = maxValue - minValue
        
        var drawingPoints: [CGPoint] = []
        drawingPoints.reserveCapacity(points.count)
        for (index, value) in values.enumerated() {
            let x = plotFrame.minX + CGFloat(index) * plotFrame.width / CGFloat(points.count - 1)
            let y: CGFloat = if span > 0 {
                plotFrame.minY + CGFloat(1 - (value - minValue) / span) * plotFrame.height
            } else {
                plotFrame.midY
            }
            drawingPoints.append(CGPoint(x: x, y: y))
        }
        
        let linePath = CGMutablePath()
        linePath.move(to: drawingPoints[0])
        for point in drawingPoints.dropFirst() {
            linePath.addLine(to: point)
        }
        lineLayer.path = linePath
        lineLayer.strokeColor = baseColor.cgColor
        
        if let fillPath = linePath.mutableCopy() {
            fillPath.addLine(to: CGPoint(x: plotFrame.maxX, y: bounds.height))
            fillPath.addLine(to: CGPoint(x: plotFrame.minX, y: bounds.height))
            fillPath.closeSubpath()
            fillMaskLayer.path = fillPath
        } else {
            fillMaskLayer.path = nil
        }
        fillGradientLayer.startPoint = CGPoint(x: 0.5, y: plotFrame.minY / bounds.height)
        fillGradientLayer.endPoint = CGPoint(x: 0.5, y: 1)
        fillGradientLayer.colors = [
            baseColor.withAlphaComponent(0.16).cgColor,
            baseColor.withAlphaComponent(0).cgColor,
        ]
        
        if let index = scrubController.highlightedIndex, index < points.count {
            let point = drawingPoints[index]
            let timeText = WalletBalanceTimeFormatter.scrubLabel(
                timestampMilliseconds: points[index].timestampMilliseconds,
                range: range,
            )
            scrubController.updateOverlay(
                point: point,
                timeText: timeText,
                accentColor: baseColor,
                traitCollection: traitCollection,
            )
        } else {
            scrubController.updateOverlay(
                point: nil,
                timeText: nil,
                accentColor: baseColor,
                traitCollection: traitCollection,
            )
            if span > 0, let maximumLabel, let minimumLabel {
                let ringColor = (R.color.background() ?? .systemBackground)
                    .resolvedColor(with: traitCollection)
                    .cgColor
                let items: [(UILabel, CALayer, Double, Bool)] = [
                    (maximumLabel, maximumDotLayer, maxValue, true),
                    (minimumLabel, minimumDotLayer, minValue, false),
                ]
                for (label, dotLayer, value, isMaximum) in items {
                    guard let index = values.firstIndex(of: value) else {
                        continue
                    }
                    let point = drawingPoints[index]
                    dotLayer.backgroundColor = baseColor.cgColor
                    dotLayer.borderColor = ringColor
                    dotLayer.position = point
                    dotLayer.isHidden = false
                    
                    label.textColor = baseColor
                    label.text = CurrencyFormatter.localizedString(
                        from: points[index].valueUSD * Currency.current.decimalRate,
                        format: .fiatMoneyPrecision,
                        sign: .never,
                        symbol: .currencySymbol,
                    )
                    let size = label.intrinsicContentSize
                    let width = min(ceil(size.width), plotFrame.width)
                    let x = min(max(point.x - width / 2, plotFrame.minX), plotFrame.maxX - width)
                    let y = isMaximum
                        ? max(0, point.y - dotRadius - Self.extremumLabelGap - size.height)
                        : min(bounds.height - size.height, point.y + dotRadius + Self.extremumLabelGap)
                    label.frame = CGRect(x: x, y: y, width: width, height: size.height)
                    label.isHidden = false
                }
            }
        }
    }
    
}

final class WalletPnLBarChartView: UIView {
    
    private static let topScrubSpace: CGFloat = 20
    private static let bottomInset: CGFloat = 6
    private static let yAxisPadding: CGFloat = 6
    private static let maxTickCount = 5
    private static let minZeroBarHeight: CGFloat = 1.5
    private static let yAxisLabelHeight: CGFloat = 14
    private static let minMidpointSpace: CGFloat = 56
    
    var onHighlightIndexChanged: ((Int?) -> Void)?
    
    private let gridContainerLayer = CALayer()
    private let zeroLineLayer = CAShapeLayer()
    private let barsContainerLayer = CALayer()
    
    private lazy var scrubController = BalanceChartScrubController { [weak self] index in
        self?.redraw()
        self?.onHighlightIndexChanged?(index)
    }
    
    private var gridLineLayers: [CAShapeLayer] = []
    private var barLayers: [CAShapeLayer] = []
    private var yAxisLabels: [UILabel] = []
    private var points: [BalancePnLPoint] = []
    private var range: BalanceHistoryRange = .week
    private var lastLayoutBounds: CGRect = .zero
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        
        layer.addSublayer(gridContainerLayer)
        zeroLineLayer.fillColor = UIColor.clear.cgColor
        zeroLineLayer.lineWidth = 1
        gridContainerLayer.addSublayer(zeroLineLayer)
        layer.addSublayer(barsContainerLayer)
        
        for _ in 0..<Self.maxTickCount {
            let gridLayer = CAShapeLayer()
            gridLayer.fillColor = UIColor.clear.cgColor
            gridLayer.lineWidth = 0.6
            gridContainerLayer.insertSublayer(gridLayer, below: zeroLineLayer)
            gridLineLayers.append(gridLayer)
            
            let label = UILabel()
            label.font = .systemFont(ofSize: 10)
            label.lineBreakMode = .byClipping
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.75
            addSubview(label)
            yAxisLabels.append(label)
        }
        
        scrubController.attach(to: self)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds != lastLayoutBounds {
            lastLayoutBounds = bounds
            redraw()
        }
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            redraw()
        }
    }
    
    func update(
        points: [BalancePnLPoint],
        range: BalanceHistoryRange,
    ) {
        let hasRenderableBars = !points.isEmpty
        self.points = points
        self.range = range
        isUserInteractionEnabled = hasRenderableBars
        scrubController.resetHighlight()
        redraw()
    }
    
    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        
        gridContainerLayer.frame = bounds
        zeroLineLayer.frame = bounds
        barsContainerLayer.frame = bounds
        
        let risingColor = MarketColor.rising.uiColor.resolvedColor(with: traitCollection)
        let fallingColor = MarketColor.falling.uiColor.resolvedColor(with: traitCollection)
        let outlineColor = (R.color.outline_primary() ?? .separator).resolvedColor(with: traitCollection)
        let zeroLineColor = (R.color.text() ?? .label).resolvedColor(with: traitCollection).withAlphaComponent(0.55)
        let dimmedColor = (R.color.text_tertiary() ?? .secondaryLabel).resolvedColor(with: traitCollection).withAlphaComponent(0.25)
        
        let plotHeight = max(bounds.height - Self.topScrubSpace - Self.bottomInset, 1)
        guard !points.isEmpty, bounds.width > 0, plotHeight > 0 else {
            zeroLineLayer.path = nil
            for layer in gridLineLayers {
                layer.path = nil
            }
            for label in yAxisLabels {
                label.text = nil
                label.isHidden = true
            }
            for barLayer in barLayers {
                barLayer.path = nil
            }
            scrubController.updatePlot(pointCount: 0, plotFrame: .zero, usesSlotMapping: true)
            scrubController.updateOverlay(
                point: nil,
                timeText: nil,
                accentColor: risingColor,
                traitCollection: traitCollection,
            )
            return
        }
        
        let isRTL = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let fiatRate = (Currency.current.decimalRate as NSDecimalNumber).doubleValue
        let axis = WaterfallChartYAxis.make(from: points, fiatRate: fiatRate)
        let plotMinY = Self.topScrubSpace
        let plotMaxY = plotMinY + plotHeight
        let zeroY = plotMinY + CGFloat(axis.zeroFractionFromTop) * plotHeight
        
        // One denominator for every tick, so bar heights stay proportional. Ticks are ratios: 1.00 means 100%.
        let fiatCostBasis = ((points.last?.cumulativeCostBasisUSD ?? 0) as NSDecimalNumber).doubleValue * fiatRate
        let ratioScale = fiatCostBasis > 0 ? 1 / fiatCostBasis : 0
        let span = (axis.maxValue - axis.minValue) * ratioScale
        let fractionDigits: Int = if span >= 200 {
            0
        } else if span > 0 {
            min(max(1 - Int(floor(log10(span))), 2), 6)
        } else {
            2
        }
        let posixLocale = Locale(identifier: "en_US_POSIX")
        let zeroText = fractionDigits == 0 ? "0" : "0." + String(repeating: "0", count: fractionDigits)
        
        func formatTick(_ tick: Double) -> String {
            let absTick = abs(tick)
            let sign = tick < 0 ? "-" : ""
            if !tick.isFinite || absTick == 0 {
                return zeroText
            }
            if absTick >= 1000 || (fractionDigits == 0 && absTick.rounded() >= 1000) {
                let units: [(divisor: Double, suffix: String)] = [
                    (1_000_000_000, "B"),
                    (1_000_000, "M"),
                    (1_000, "K"),
                ]
                var unitIndex = units.firstIndex { absTick >= $0.divisor } ?? units.count - 1
                var scaled = (absTick / units[unitIndex].divisor * 10).rounded() / 10
                if scaled >= 1000 && unitIndex > 0 {
                    unitIndex -= 1
                    scaled = (absTick / units[unitIndex].divisor * 10).rounded() / 10
                }
                let number = if scaled == scaled.rounded(.towardZero) {
                    String(format: "%.0f", locale: posixLocale, scaled)
                } else {
                    String(format: "%.1f", locale: posixLocale, scaled)
                }
                return sign + number + units[unitIndex].suffix
            }
            if fractionDigits == 0 {
                let rounded = absTick.rounded()
                return rounded == 0 ? "0" : sign + String(format: "%.0f", locale: posixLocale, rounded)
            }
            let multiplier = pow(10, Double(fractionDigits))
            let rounded = (absTick * multiplier).rounded() / multiplier
            return rounded == 0
                ? zeroText
                : sign + String(format: "%.\(fractionDigits)f", locale: posixLocale, rounded)
        }
        
        func ratioTick(_ value: Double) -> String {
            formatTick(value * ratioScale)
        }
        
        struct TickItem {
            
            let y: CGFloat
            let text: String
            let isZero: Bool
            var labelY: CGFloat
            var showsLabel: Bool
            
        }
        
        let labelHeight = Self.yAxisLabelHeight
        let minTopLabelY = plotMinY - 6
        let zeroLabelY = min(max(zeroY - labelHeight / 2, minTopLabelY), bounds.height - labelHeight)
        var ticks: [TickItem] = [
            TickItem(y: zeroY, text: zeroText, isZero: true, labelY: zeroLabelY, showsLabel: true),
        ]
        if axis.maxValue > 0 {
            var topLabelY = min(max(plotMinY - labelHeight / 2, minTopLabelY), bounds.height - labelHeight)
            var showsTopLabel = true
            if zeroLabelY - topLabelY < labelHeight {
                let nudged = zeroLabelY - labelHeight
                if nudged >= minTopLabelY {
                    topLabelY = nudged
                } else {
                    showsTopLabel = false
                }
            }
            ticks.append(
                TickItem(
                    y: plotMinY,
                    text: ratioTick(axis.maxValue),
                    isZero: false,
                    labelY: topLabelY,
                    showsLabel: showsTopLabel,
                )
            )
            let topSpace = zeroY - plotMinY
            if topSpace >= Self.minMidpointSpace {
                let midY = (plotMinY + zeroY) / 2
                let midLabelY = min(max(midY - labelHeight / 2, 0), bounds.height - labelHeight)
                ticks.append(
                    TickItem(
                        y: midY,
                        text: ratioTick(axis.maxValue / 2),
                        isZero: false,
                        labelY: midLabelY,
                        showsLabel: true,
                    )
                )
            }
        }
        if axis.minValue < 0 {
            var bottomLabelY = min(max(plotMaxY - labelHeight / 2, 0), bounds.height - labelHeight)
            var showsBottomLabel = true
            if bottomLabelY - zeroLabelY < labelHeight {
                let nudged = zeroLabelY + labelHeight
                if nudged + labelHeight <= bounds.height {
                    bottomLabelY = nudged
                } else {
                    showsBottomLabel = false
                }
            }
            ticks.append(
                TickItem(
                    y: plotMaxY,
                    text: ratioTick(axis.minValue),
                    isZero: false,
                    labelY: bottomLabelY,
                    showsLabel: showsBottomLabel,
                )
            )
            let bottomSpace = plotMaxY - zeroY
            if bottomSpace >= Self.minMidpointSpace {
                let midY = (zeroY + plotMaxY) / 2
                let midLabelY = min(max(midY - labelHeight / 2, 0), bounds.height - labelHeight)
                ticks.append(
                    TickItem(
                        y: midY,
                        text: ratioTick(axis.minValue / 2),
                        isZero: false,
                        labelY: midLabelY,
                        showsLabel: true,
                    )
                )
            }
        }
        
        var maxLabelWidth: CGFloat = 0
        for (index, label) in yAxisLabels.enumerated() {
            label.textAlignment = isRTL ? .left : .right
            if index < ticks.count, ticks[index].showsLabel {
                let tick = ticks[index]
                label.text = tick.text
                label.textColor = tick.isZero ? R.color.text() : R.color.text_tertiary()
                label.isHidden = false
                maxLabelWidth = max(maxLabelWidth, ceil(label.intrinsicContentSize.width))
            } else {
                label.text = nil
                label.isHidden = true
            }
        }
        
        let axisWidth = maxLabelWidth + Self.yAxisPadding
        let plotWidth = max(bounds.width - axisWidth, 0)
        let plotFrame = CGRect(
            x: isRTL ? axisWidth : 0,
            y: plotMinY,
            width: plotWidth,
            height: plotHeight,
        )
        scrubController.updatePlot(pointCount: points.count, plotFrame: plotFrame, usesSlotMapping: true)
        
        guard plotWidth > 0 else {
            zeroLineLayer.path = nil
            for layer in gridLineLayers {
                layer.path = nil
            }
            for barLayer in barLayers {
                barLayer.path = nil
            }
            scrubController.updateOverlay(
                point: nil,
                timeText: nil,
                accentColor: risingColor,
                traitCollection: traitCollection,
            )
            return
        }
        
        let labelX = isRTL ? 0 : bounds.width - maxLabelWidth
        let zeroPath = CGMutablePath()
        zeroPath.move(to: CGPoint(x: plotFrame.minX, y: zeroY))
        zeroPath.addLine(to: CGPoint(x: plotFrame.maxX, y: zeroY))
        zeroLineLayer.path = zeroPath
        zeroLineLayer.strokeColor = zeroLineColor.cgColor
        
        var gridLayerIndex = 0
        for (index, tick) in ticks.enumerated() {
            if tick.showsLabel, index < yAxisLabels.count {
                yAxisLabels[index].frame = CGRect(
                    x: labelX,
                    y: tick.labelY,
                    width: maxLabelWidth,
                    height: labelHeight,
                )
            }
            if !tick.isZero, gridLayerIndex < gridLineLayers.count {
                let gridPath = CGMutablePath()
                gridPath.move(to: CGPoint(x: plotFrame.minX, y: tick.y))
                gridPath.addLine(to: CGPoint(x: plotFrame.maxX, y: tick.y))
                let gridLayer = gridLineLayers[gridLayerIndex]
                gridLayer.frame = bounds
                gridLayer.path = gridPath
                gridLayer.strokeColor = outlineColor.withAlphaComponent(0.35).cgColor
                gridLayerIndex += 1
            }
        }
        while gridLayerIndex < gridLineLayers.count {
            gridLineLayers[gridLayerIndex].path = nil
            gridLayerIndex += 1
        }
        
        while barLayers.count < points.count {
            let layer = CAShapeLayer()
            barsContainerLayer.addSublayer(layer)
            barLayers.append(layer)
        }
        while barLayers.count > points.count {
            barLayers.removeLast().removeFromSuperlayer()
        }
        
        let slotWidth = plotFrame.width / CGFloat(points.count)
        let barWidth = min(max(slotWidth * 0.65, 2), 10)
        let highlightedIndex = scrubController.highlightedIndex
        
        for (index, point) in points.enumerated() {
            let barLayer = barLayers[index]
            barLayer.frame = bounds
            let startValue = (point.startCumulativePnLUSD as NSDecimalNumber).doubleValue * fiatRate
            let endValue = (point.cumulativePnLUSD as NSDecimalNumber).doubleValue * fiatRate
            let yStart = plotFrame.minY + CGFloat(axis.yFractionFromTop(for: startValue)) * plotFrame.height
            let yEnd = plotFrame.minY + CGFloat(axis.yFractionFromTop(for: endValue)) * plotFrame.height
            let topY = min(yStart, yEnd)
            let bottomY = max(yStart, yEnd)
            let rawHeight = bottomY - topY
            let centerX = plotFrame.minX + (CGFloat(index) + 0.5) * slotWidth
            let barX = centerX - barWidth / 2
            let rect: CGRect
            if rawHeight < Self.minZeroBarHeight {
                let clampedY = min(
                    max(yEnd - Self.minZeroBarHeight / 2, plotFrame.minY),
                    plotFrame.maxY - Self.minZeroBarHeight,
                )
                rect = CGRect(x: barX, y: clampedY, width: barWidth, height: Self.minZeroBarHeight)
            } else {
                rect = CGRect(x: barX, y: topY, width: barWidth, height: rawHeight)
            }
            let cornerRadius = min(2.0, barWidth / 2, rect.height / 2)
            barLayer.path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius).cgPath
            if let highlightedIndex, index > highlightedIndex {
                barLayer.fillColor = dimmedColor.cgColor
            } else {
                let baseColor = point.intervalPnLUSD >= 0 ? risingColor : fallingColor
                barLayer.fillColor = baseColor.cgColor
            }
        }
        
        if let index = highlightedIndex, index < points.count {
            let point = points[index]
            let endValue = (point.cumulativePnLUSD as NSDecimalNumber).doubleValue * fiatRate
            let yEnd = plotFrame.minY + CGFloat(axis.yFractionFromTop(for: endValue)) * plotFrame.height
            let centerX = plotFrame.minX + (CGFloat(index) + 0.5) * slotWidth
            let accentColor = point.intervalPnLUSD >= 0 ? risingColor : fallingColor
            let timeText = WalletBalanceTimeFormatter.scrubLabel(
                timestampMilliseconds: point.timestampMilliseconds,
                range: range,
            )
            scrubController.updateOverlay(
                point: CGPoint(x: centerX, y: yEnd),
                timeText: timeText,
                accentColor: accentColor,
                traitCollection: traitCollection,
            )
        } else {
            scrubController.updateOverlay(
                point: nil,
                timeText: nil,
                accentColor: risingColor,
                traitCollection: traitCollection,
            )
        }
    }
    
}

final class WalletBalanceChangeView: UIView {
    
    var onTapTodayInfo: (() -> Void)?
    
    private let underlineLayer = CAShapeLayer()
    
    private weak var pillContainerView: UIView?
    private weak var changeAmountLabel: RollingNumberLabel?
    private weak var percentagePrefixLabel: UILabel?
    private weak var changePercentageLabel: RollingNumberLabel?
    private weak var percentageSuffixLabel: UILabel?
    private weak var periodButton: UIButton?
    
    private var showsTodayInfo = false
    private var lastPeriodTitle: String?
    private var pillMarketColor: MarketColor?
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        
        let changeAmountLabel = RollingNumberLabel()
        changeAmountLabel.highlightChangedSuffix = false
        changeAmountLabel.setContentHuggingPriority(.required, for: .horizontal)
        changeAmountLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let percentagePrefixLabel = UILabel()
        percentagePrefixLabel.text = " ("
        percentagePrefixLabel.adjustsFontForContentSizeCategory = true
        percentagePrefixLabel.setContentHuggingPriority(.required, for: .horizontal)
        percentagePrefixLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let changePercentageLabel = RollingNumberLabel()
        changePercentageLabel.highlightChangedSuffix = false
        changePercentageLabel.setContentHuggingPriority(.required, for: .horizontal)
        changePercentageLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let percentageSuffixLabel = UILabel()
        percentageSuffixLabel.text = ")"
        percentageSuffixLabel.adjustsFontForContentSizeCategory = true
        percentageSuffixLabel.setContentHuggingPriority(.required, for: .horizontal)
        percentageSuffixLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let pillStackView = UIStackView(arrangedSubviews: [
            changeAmountLabel,
            percentagePrefixLabel,
            changePercentageLabel,
            percentageSuffixLabel,
        ])
        pillStackView.axis = .horizontal
        pillStackView.alignment = .center
        pillStackView.spacing = 0
        
        let pillContainerView = UIView()
        pillContainerView.layer.cornerRadius = 4
        pillContainerView.layer.masksToBounds = true
        pillContainerView.setContentHuggingPriority(.required, for: .horizontal)
        pillContainerView.setContentCompressionResistancePriority(.required, for: .horizontal)
        pillContainerView.addSubview(pillStackView)
        pillStackView.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(UIEdgeInsets(top: 2, left: 4, bottom: 2, right: 4))
        }
        
        let periodButton = UIButton(type: .system)
        var buttonConfig = UIButton.Configuration.plain()
        buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0)
        buttonConfig.baseForegroundColor = R.color.text_tertiary()
        buttonConfig.titleLineBreakMode = .byClipping
        periodButton.configuration = buttonConfig
        periodButton.addTarget(self, action: #selector(handleTapPeriodButton), for: .touchUpInside)
        periodButton.setContentHuggingPriority(.required, for: .horizontal)
        periodButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        underlineLayer.fillColor = UIColor.clear.cgColor
        underlineLayer.lineWidth = 1
        underlineLayer.lineDashPattern = [2, 2]
        underlineLayer.isHidden = true
        periodButton.layer.addSublayer(underlineLayer)
        
        let stackView = UIStackView(arrangedSubviews: [pillContainerView, periodButton])
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 4
        addSubview(stackView)
        stackView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        
        self.pillContainerView = pillContainerView
        self.changeAmountLabel = changeAmountLabel
        self.percentagePrefixLabel = percentagePrefixLabel
        self.changePercentageLabel = changePercentageLabel
        self.percentageSuffixLabel = percentageSuffixLabel
        self.periodButton = periodButton
        
        updatePillFonts()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(updatePillColors),
            name: AppGroupUserDefaults.User.marketColorAppearanceDidChangeNotification,
            object: nil,
        )
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        guard let periodButton, !underlineLayer.isHidden else {
            underlineLayer.path = nil
            return
        }
        periodButton.layoutIfNeeded()
        guard let titleFrame = periodButton.titleLabel?.frame, titleFrame.width > 0 else {
            underlineLayer.path = nil
            return
        }
        let y = titleFrame.maxY + 1
        let path = CGMutablePath()
        path.move(to: CGPoint(x: titleFrame.minX, y: y))
        path.addLine(to: CGPoint(x: titleFrame.maxX, y: y))
        underlineLayer.frame = periodButton.bounds
        underlineLayer.path = path
        underlineLayer.strokeColor = (R.color.text_tertiary() ?? .secondaryLabel)
            .resolvedColor(with: traitCollection)
            .cgColor
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            updatePillFonts()
        }
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            updatePillColors()
            setNeedsLayout()
        }
    }
    
    private static func percentageText(_ percentage: Decimal, change: Decimal) -> String? {
        guard let text = NumberFormatter.percentage.string(decimal: abs(percentage) / 100) else {
            return nil
        }
        return change < 0 && percentage < 0 ? "-" + text : text
    }
    
    static func applyPillStyle(
        to label: InsetLabel,
        amountUSD: Decimal,
        percentage: Decimal?,
    ) {
        let fiatChange = amountUSD * Currency.current.decimalRate
        let absFiatRounded = abs(WalletBalanceCalculator.rounded(fiatChange, scale: 2, mode: .down))
        let displayChange = absFiatRounded == 0 ? Decimal.zero : fiatChange
        let formattedFiat = CurrencyFormatter.localizedString(
            from: displayChange,
            format: .fiatMoneyPrecision,
            sign: .always,
            symbol: .currencySymbol,
        )
        let text: String
        if let percentage,
           let percentText = percentageText(percentage, change: displayChange)
        {
            text = "\(formattedFiat) (\(percentText))"
        } else {
            text = formattedFiat
        }
        let color = MarketColor.byValue(displayChange).uiColor
        label.text = text
        label.textColor = color
        label.backgroundColor = color.withAlphaComponent(0.1)
    }
    
    func containsTodayButtonTouch(_ touch: UITouch) -> Bool {
        guard showsTodayInfo, let periodButton else {
            return false
        }
        return periodButton.bounds.contains(touch.location(in: periodButton))
    }
    
    func reset() {
        changeAmountLabel?.reset()
        changePercentageLabel?.reset()
    }
    
    func update(
        change: WalletBalanceChange?,
        periodTitle: String?,
        showsTodayInfo: Bool,
        reserveSpaceWhenEmpty: Bool,
        animated: Bool,
    ) {
        guard let periodButton else {
            return
        }
        self.showsTodayInfo = showsTodayInfo
        if let change {
            alpha = 1
            isHidden = false
            let fiatChange = change.changeUSD * Currency.current.decimalRate
            let absFiatRounded = abs(WalletBalanceCalculator.rounded(fiatChange, scale: 2, mode: .down))
            let displayChange = absFiatRounded == 0 ? Decimal.zero : fiatChange
            let formattedFiat = CurrencyFormatter.localizedString(
                from: displayChange,
                format: .fiatMoneyPrecision,
                sign: .always,
                symbol: .currencySymbol,
            )
            let marketColor = MarketColor.byValue(displayChange)
            pillMarketColor = marketColor
            updatePillColors()
            changeAmountLabel?.setText(formattedFiat, animated: animated)
            if let percentText = Self.percentageText(change.percentage, change: displayChange) {
                percentagePrefixLabel?.isHidden = false
                changePercentageLabel?.isHidden = false
                percentageSuffixLabel?.isHidden = false
                changePercentageLabel?.setText(percentText, animated: animated)
            } else {
                percentagePrefixLabel?.isHidden = true
                changePercentageLabel?.isHidden = true
                percentageSuffixLabel?.isHidden = true
                changePercentageLabel?.reset()
            }
            periodButton.isHidden = false
            if let periodTitle {
                periodButton.alpha = 1
                periodButton.isUserInteractionEnabled = showsTodayInfo
                if lastPeriodTitle != periodTitle {
                    lastPeriodTitle = periodTitle
                    var config = periodButton.configuration ?? .plain()
                    var attributes = AttributeContainer()
                    attributes.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 12))
                    attributes.foregroundColor = R.color.text_tertiary()
                    config.attributedTitle = AttributedString(periodTitle, attributes: attributes)
                    UIView.performWithoutAnimation {
                        periodButton.configuration = config
                    }
                }
                underlineLayer.isHidden = !showsTodayInfo
                setNeedsLayout()
            } else {
                periodButton.alpha = 0
                periodButton.isUserInteractionEnabled = false
                underlineLayer.isHidden = true
            }
        } else {
            self.showsTodayInfo = false
            periodButton.isUserInteractionEnabled = false
            underlineLayer.isHidden = true
            if reserveSpaceWhenEmpty {
                isHidden = false
                alpha = 0
            } else {
                isHidden = true
                alpha = 1
            }
        }
    }
    
    @objc private func handleTapPeriodButton() {
        guard showsTodayInfo else {
            return
        }
        onTapTodayInfo?()
    }
    
    @objc private func updatePillColors() {
        guard let pillMarketColor else {
            return
        }
        let color = pillMarketColor.uiColor
        changeAmountLabel?.marketColor = pillMarketColor
        changePercentageLabel?.marketColor = pillMarketColor
        percentagePrefixLabel?.textColor = color
        percentageSuffixLabel?.textColor = color
        pillContainerView?.backgroundColor = color.withAlphaComponent(0.1)
    }
    
    private func updatePillFonts() {
        let font = UIFontMetrics.default.scaledFont(
            for: .systemFont(ofSize: 12, weight: .regular),
            compatibleWith: traitCollection,
        )
        changeAmountLabel?.font = font
        changePercentageLabel?.font = font
        percentagePrefixLabel?.font = font
        percentageSuffixLabel?.font = font
    }
    
}

final class WalletBalanceChartModeToggleView: UIView {
    
    var onSelectMode: ((BalanceChartMode) -> Void)?
    
    private weak var valueButton: UIButton?
    private weak var pnlButton: UIButton?
    
    private var selectedMode: BalanceChartMode = .value
    private var hasAppliedConfiguration = false
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = R.color.background_quaternary()
        layer.cornerRadius = 8
        layer.masksToBounds = true
        
        let valueButton = UIButton(type: .system)
        valueButton.addTarget(self, action: #selector(selectValueMode), for: .touchUpInside)
        let pnlButton = UIButton(type: .system)
        pnlButton.addTarget(self, action: #selector(selectPnLMode), for: .touchUpInside)
        
        let stackView = UIStackView(arrangedSubviews: [valueButton, pnlButton])
        stackView.axis = .horizontal
        stackView.alignment = .fill
        stackView.spacing = 2
        addSubview(stackView)
        stackView.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(2)
        }
        
        self.valueButton = valueButton
        self.pnlButton = pnlButton
        update(selectedMode: .value)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            applyButtonStyles()
        }
    }
    
    func update(selectedMode: BalanceChartMode) {
        if hasAppliedConfiguration && self.selectedMode == selectedMode {
            return
        }
        self.selectedMode = selectedMode
        applyButtonStyles()
    }
    
    @objc private func selectValueMode() {
        guard selectedMode != .value else {
            return
        }
        onSelectMode?(.value)
    }
    
    @objc private func selectPnLMode() {
        guard selectedMode != .pnl else {
            return
        }
        onSelectMode?(.pnl)
    }
    
    private func applyButtonStyles() {
        guard let valueButton, let pnlButton else {
            return
        }
        hasAppliedConfiguration = true
        let items: [(button: UIButton, title: String, mode: BalanceChartMode)] = [
            (valueButton, R.string.localizable.value(), .value),
            (pnlButton, R.string.localizable.pnl(), .pnl),
        ]
        UIView.performWithoutAnimation {
            for item in items {
                let isSelected = item.mode == selectedMode
                var config = UIButton.Configuration.plain()
                config.cornerStyle = .fixed
                config.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6)
                var attributes = AttributeContainer()
                attributes.font = UIFontMetrics.default.scaledFont(
                    for: .systemFont(ofSize: 12, weight: .medium)
                )
                attributes.foregroundColor = isSelected ? R.color.text() : R.color.text_tertiary()
                config.attributedTitle = AttributedString(item.title, attributes: attributes)
                config.background.backgroundColor = isSelected ? R.color.background() : .clear
                config.background.cornerRadius = 6
                item.button.configuration = config
            }
        }
    }
    
}
