import UIKit
import MixinServices

final class RollingNumberLabel: UIView {

    var font: UIFont {
        get { tabularFont }
        set {
            let descriptor = newValue.fontDescriptor.addingAttributes([
                .featureSettings: [[
                    UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
                ]],
            ])
            tabularFont = UIFont(descriptor: descriptor, size: newValue.pointSize)
            rebuildSlots()
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }
    var textColor: UIColor = .label { didSet { setNeedsDisplay() } }
    var marketColor: MarketColor? { didSet { setNeedsDisplay() } }
    var flashUpColor: UIColor?
    var flashDownColor: UIColor?
    var highlightChangedSuffix = true

    private let roll = ScalarProgressAnimator(duration: 0.22)
    private let flash = ScalarProgressAnimator(duration: 0.60)
    private var tabularFont = UIFont.monospacedDigitSystemFont(ofSize: 17, weight: .regular)
    private var currentText = ""
    private var previousDigits: [Int: Character] = [:]
    private var direction = 0
    private var suffixStart = 0
    private var slots: [(character: Character, x: CGFloat)] = []

    override var intrinsicContentSize: CGSize { sizeThatFits(.zero) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let width = currentText.reduce(CGFloat.zero) { $0 + width(of: $1) }
        return CGSize(width: ceil(width), height: ceil(font.lineHeight))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuildSlots()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let y = (bounds.height - font.lineHeight) / 2
        let t = PriceRangeAnimator.fastOutSlowInEase(roll.progress)
        let offset = direction < 0 ? -font.lineHeight : font.lineHeight
        let baseColor = (marketColor?.uiColor ?? textColor).resolvedColor(with: traitCollection)
        let flashColor = (direction > 0 ? flashUpColor : flashDownColor)?.resolvedColor(with: traitCollection)
        let fade = PriceRangeAnimator.fastOutSlowInEase((flash.progress * 0.60 - 0.14) / 0.46)
        for (index, slot) in slots.enumerated() {
            let color: UIColor
            if index >= suffixStart, fade < 1, let flashColor {
                let fraction = 1 - fade
                var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
                var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
                baseColor.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
                flashColor.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
                color = UIColor(
                    red: r1 + (r2 - r1) * fraction,
                    green: g1 + (g2 - g1) * fraction,
                    blue: b1 + (b2 - b1) * fraction,
                    alpha: a1 + (a2 - a1) * fraction,
                )
            } else {
                color = baseColor
            }
            func draw(_ character: Character, offsetY: CGFloat, alpha: CGFloat) {
                let origin = CGPoint(x: slot.x, y: y + offsetY)
                let glyph = String(character) as NSString
                glyph.draw(at: origin, withAttributes: [.font: font, .foregroundColor: color.withAlphaComponent(color.cgColor.alpha * alpha)])
            }
            if t < 1, let previous = previousDigits[index] {
                draw(previous, offsetY: -offset * t, alpha: 1 - t)
                draw(slot.character, offsetY: offset * (1 - t), alpha: t)
            } else {
                draw(slot.character, offsetY: 0, alpha: 1)
            }
        }
    }

    static func parseRollingNumber(_ text: String) -> Decimal? {
        var cleaned = ""
        var seenDot = false
        var seenDigit = false
        for character in text {
            if let digit = character.wholeNumberValue, (0...9).contains(digit) {
                cleaned.append(String(digit))
                seenDigit = true
            } else if character == ".", !seenDot {
                cleaned.append(character)
                seenDot = true
            } else if cleaned.isEmpty, character == "-" || character == "+" {
                cleaned.append(character)
            }
        }
        return seenDigit ? Decimal(string: cleaned, locale: .enUSPOSIX) : nil
    }

    static func findChangedSuffixStart(previous: String, current: String) -> Int {
        guard !previous.isEmpty, previous != current else { return current.count }
        if previous.count != current.count {
            guard let dot = current.firstIndex(of: ".") else { return 0 }
            return current.distance(from: current.startIndex, to: dot) + 1
        }
        return zip(previous, current).prefix(while: { $0 == $1 }).count
    }

    // Pairs digits by place value so trailing-zero trimming never shifts digits across the decimal separator.
    static func previousDigitsBySlot(
        previous: String,
        current: String,
        decimalSeparator: String,
    ) -> [Int: Character] {
        func placedDigits(_ text: String) -> [(index: Int, place: Int, digit: Character)] {
            let characters = Array(text)
            let separator = Array(decimalSeparator)
            let separatorIndex = separator.isEmpty ? nil : characters.indices.first { index in
                characters[index...].starts(with: separator)
            }
            var digits: [(index: Int, place: Int, digit: Character)] = []
            var place = 0
            for index in stride(from: (separatorIndex ?? characters.count) - 1, through: 0, by: -1)
            where characters[index].wholeNumberValue != nil {
                digits.append((index, place, characters[index]))
                place += 1
            }
            if let separatorIndex {
                place = -1
                for index in (separatorIndex + separator.count)..<characters.count
                where characters[index].wholeNumberValue != nil {
                    digits.append((index, place, characters[index]))
                    place -= 1
                }
            }
            return digits
        }
        var previousByPlace: [Int: Character] = [:]
        for item in placedDigits(previous) {
            previousByPlace[item.place] = item.digit
        }
        var result: [Int: Character] = [:]
        for item in placedDigits(current) {
            if let digit = previousByPlace[item.place], digit != item.digit {
                result[item.index] = digit
            }
        }
        return result
    }
    
    func setText(_ newText: String, animated: Bool) {
        guard currentText != newText else { return }
        let previous = currentText
        currentText = newText
        accessibilityLabel = newText
        rebuildSlots()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        previousDigits.removeAll(keepingCapacity: true)
        guard animated, !previous.isEmpty else {
            roll.snapToEnd()
            flash.snapToEnd()
            return
        }
        // Normalize localized display separators while retaining character positions for the highlight.
        func normalized(_ text: String) -> String {
            let text = text.replacingOccurrences(of: "−", with: "-")
            guard let separator = Locale.current.decimalSeparator, separator != "." else { return text }
            return text.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: separator, with: ".")
        }
        let oldText = normalized(previous)
        let nextText = normalized(newText)
        if let old = Self.parseRollingNumber(oldText), let new = Self.parseRollingNumber(nextText) {
            direction = (new as NSDecimalNumber).compare(old as NSDecimalNumber).rawValue
        } else {
            direction = 0
        }
        previousDigits = Self.previousDigitsBySlot(
            previous: previous,
            current: newText,
            decimalSeparator: Locale.current.decimalSeparator ?? ".",
        )
        if !previousDigits.isEmpty { roll.start() } else { roll.snapToEnd() }
        suffixStart = highlightChangedSuffix ? Self.findChangedSuffixStart(previous: oldText, current: nextText) : 0
        if (direction > 0 && flashUpColor != nil) || (direction < 0 && flashDownColor != nil) {
            flash.start()
        } else {
            flash.snapToEnd()
        }
    }

    func reset() {
        setText("", animated: false)
    }

    private func configure() {
        isOpaque = false
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        let redraw: () -> Void = { [weak self] in self?.setNeedsDisplay() }
        roll.onUpdate = redraw
        flash.onUpdate = redraw
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(UIView.setNeedsDisplay as (UIView) -> () -> Void),
            name: AppGroupUserDefaults.User.marketColorAppearanceDidChangeNotification,
            object: nil,
        )
    }

    private func rebuildSlots() {
        var x: CGFloat = 0
        slots = currentText.map { character in
            defer { x += width(of: character) }
            return (character, x)
        }
    }

    private func width(of character: Character) -> CGFloat {
        (String(character) as NSString).size(withAttributes: [.font: font]).width
    }

}
