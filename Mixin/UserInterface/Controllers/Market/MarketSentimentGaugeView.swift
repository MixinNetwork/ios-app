import UIKit

final class MarketSentimentGaugeView: UIView {
    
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
        prepare()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        prepare()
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
    
    private func prepare() {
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
