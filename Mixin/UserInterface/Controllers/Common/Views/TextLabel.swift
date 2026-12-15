import UIKit

class TextLabel: CoreTextLabel {
    
    enum TextAlignment {
        
        case left
        case center
        
        var ctTextAlignment: CTTextAlignment {
            switch self {
            case .left:
                return .left
            case .center:
                return .center
            }
        }
        
    }
    
    override static var layerClass: AnyClass {
        Layer.self
    }
    
    var text: String {
        get {
            textStorage
        }
        set {
            setText(newValue, additionalLinks: [:])
        }
    }
    
    var font: UIFont = .systemFont(ofSize: 14) {
        didSet {
            typesetIfNeeded(oldValue: oldValue, newValue: font)
        }
    }
    
    var textColor: UIColor = .text {
        didSet {
            typesetIfNeeded(oldValue: oldValue, newValue: textColor)
        }
    }
    
    var linkColor: UIColor = .theme {
        didSet {
            typesetIfNeeded(oldValue: oldValue, newValue: linkColor)
        }
    }
    
    var textAlignment: TextAlignment = .center {
        didSet {
            typesetIfNeeded(oldValue: oldValue, newValue: textAlignment)
        }
    }
    
    var lineBreakMode: CTLineBreakMode = .byWordWrapping {
        didSet {
            typesetIfNeeded(oldValue: oldValue, newValue: lineBreakMode)
        }
    }
    
    var lineSpacing: CGFloat = 0 {
        didSet {
            typesetIfNeeded(oldValue: oldValue, newValue: lineSpacing)
        }
    }
    
    var paragraphSpacing: CGFloat = 0 {
        didSet {
            typesetIfNeeded(oldValue: oldValue, newValue: paragraphSpacing)
        }
    }
    
    var detectLinks = true {
        didSet {
            typesetIfNeeded(oldValue: oldValue, newValue: detectLinks)
        }
    }
    
    var maxLineCount: Int = .max {
        didSet {
            typesetIfNeeded(oldValue: oldValue, newValue: maxLineCount)
        }
    }
    
    override var bounds: CGRect {
        didSet {
            typesetIfNeeded(oldValue: oldValue.width, newValue: bounds.width)
        }
    }
    
    override var intrinsicContentSize: CGSize {
        return textSize
    }
    
    override var canBecomeFirstResponder: Bool {
        return true
    }
    
    private let linkBackgroundCornerRadius: CGFloat =  4
    
    private var textSize: CGSize = .zero
    private var textStorage = ""
    private var additionalLinks: [NSRange: URL] = [:]
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        typeset()
    }
    
    struct LayoutMetrics {
        let size: CGSize
        let lastLineWidth: CGFloat
    }
    
    static func layoutMetrics(
        text: String,
        font: UIFont,
        textAlignment: TextAlignment = .left,
        lineBreakMode: CTLineBreakMode = .byWordWrapping,
        lineSpacing: CGFloat = 0,
        paragraphSpacing: CGFloat = 0,
        maxLineCount: Int = .max,
        fittingSize: CGSize
    ) -> LayoutMetrics {
        guard !text.isEmpty else {
            return LayoutMetrics(size: CGSize(width: fittingSize.width, height: 0), lastLineWidth: 0)
        }
        let str = NSMutableAttributedString(string: text)
        let ctFont = CTFontCreateWithFontDescriptor(font.fontDescriptor as CTFontDescriptor, 0, nil)
        let paragraphStyle = makeParagraphStyle(
            font: font,
            textAlignment: textAlignment,
            lineBreakMode: lineBreakMode,
            lineSpacing: lineSpacing,
            paragraphSpacing: paragraphSpacing
        )
        let attr: [NSAttributedString.Key: Any] = [
            .ctFont: ctFont,
            .ctParagraphStyle: paragraphStyle,
        ]
        str.setAttributes(attr, range: NSRange(location: 0, length: str.mutableString.length))
        let framesetter = CTFramesetterCreateWithAttributedString(str as CFAttributedString)
        var textSize = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, .zero, nil, fittingSize, nil)
        textSize.height = min(font.lineHeight * CGFloat(maxLineCount), ceil(textSize.height))
        
        let frameSize = CGSize(width: fittingSize.width, height: textSize.height)
        let path = CGPath(rect: CGRect(origin: .zero, size: frameSize), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, .zero, path, nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        let clampedLines = Array(lines.prefix(maxLineCount))
        let lastLineWidth: CGFloat
        if let lastLine = clampedLines.last {
            let width = CTLineGetTypographicBounds(lastLine, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(lastLine)
            lastLineWidth = ceil(CGFloat(width))
        } else {
            lastLineWidth = 0
        }
        return LayoutMetrics(size: textSize, lastLineWidth: lastLineWidth)
    }
    
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        if text.isEmpty {
            return CGSize(width: size.width, height: 0)
        } else {
            return frameset(size: size).textSize
        }
    }
    
    func setText(_ text: String, additionalLinks: [NSRange: URL]) {
        let textChanged = self.textStorage != text
        let linksChanged = self.additionalLinks != additionalLinks
        guard textChanged || linksChanged else {
            return
        }
        self.textStorage = text
        self.additionalLinks = additionalLinks
        typeset()
    }
    
}

// MARK: - Private works
extension TextLabel {
    
    private class Layer: CALayer {
        
        override func action(forKey event: String) -> CAAction? {
            nil
        }
        
    }
    
    private func typesetIfNeeded<T: Equatable>(oldValue: T, newValue: T) {
        guard oldValue != newValue else {
            return
        }
        typeset()
    }
    
    private static func makeParagraphStyle(
        font: UIFont,
        textAlignment: TextAlignment,
        lineBreakMode: CTLineBreakMode,
        lineSpacing: CGFloat,
        paragraphSpacing: CGFloat
    ) -> CTParagraphStyle {
        var textAlignment = textAlignment.ctTextAlignment.rawValue
        var lineBreakMode = lineBreakMode.rawValue
        var lineSpacing = lineSpacing
        var paragraphSpacing = paragraphSpacing
        var lineHeight = font.lineHeight
        return withUnsafeBytes(of: &textAlignment) { textAlignment in
            withUnsafeBytes(of: &lineBreakMode) { lineBreakMode in
                withUnsafeBytes(of: &lineSpacing) { lineSpacing in
                    withUnsafeBytes(of: &paragraphSpacing) { paragraphSpacing in
                        withUnsafeBytes(of: &lineHeight) { lineHeight in
                            let settings = [
                                CTParagraphStyleSetting(
                                    spec: .alignment,
                                    valueSize: MemoryLayout<CTTextAlignment.RawValue>.size,
                                    value: textAlignment.baseAddress!,
                                ),
                                CTParagraphStyleSetting(
                                    spec: .lineBreakMode,
                                    valueSize: MemoryLayout<CTLineBreakMode.RawValue>.size,
                                    value: lineBreakMode.baseAddress!,
                                ),
                                CTParagraphStyleSetting(
                                    spec: .minimumLineSpacing,
                                    valueSize: MemoryLayout<CGFloat>.size,
                                    value: lineSpacing.baseAddress!,
                                ),
                                CTParagraphStyleSetting(
                                    spec: .maximumLineSpacing,
                                    valueSize: MemoryLayout<CGFloat>.size,
                                    value: lineSpacing.baseAddress!,
                                ),
                                CTParagraphStyleSetting(
                                    spec: .paragraphSpacing,
                                    valueSize: MemoryLayout<CGFloat>.size,
                                    value: paragraphSpacing.baseAddress!,
                                ),
                                CTParagraphStyleSetting(
                                    spec: .minimumLineHeight,
                                    valueSize: MemoryLayout<CGFloat>.size,
                                    value: lineHeight.baseAddress!,
                                ),
                            ]
                            return CTParagraphStyleCreate(settings, settings.count)
                        }
                    }
                }
            }
        }
    }
    
    private func frameset(size: CGSize) -> (framesetter: CTFramesetter, linksMap: [NSRange: URL], textSize: CGSize) {
        let str = NSMutableAttributedString(string: text)
        
        // Set attributes
        let descriptor = font.fontDescriptor
        let ctFont = CTFontCreateWithFontDescriptor(descriptor as CTFontDescriptor, 0, nil)
        let paragraphStyle = Self.makeParagraphStyle(
            font: font,
            textAlignment: textAlignment,
            lineBreakMode: lineBreakMode,
            lineSpacing: lineSpacing,
            paragraphSpacing: paragraphSpacing
        )
        
        let attr: [NSAttributedString.Key: Any] = [
            .ctFont: ctFont,
            .ctParagraphStyle: paragraphStyle,
            .ctForegroundColor: textColor.cgColor
        ]
        let fullRange = NSRange(location: 0, length: str.mutableString.length)
        str.setAttributes(attr, range: fullRange)
        
        var linksMap: [NSRange: URL]
        if detectLinks {
            linksMap = [:]
            Link.detector.enumerateMatches(in: text, options: []) { (result, _, _) in
                guard let result = result, let url = result.url else {
                    return
                }
                linksMap[result.range] = url
            }
            for (range, url) in additionalLinks {
                linksMap[range] = url
            }
        } else {
            linksMap = additionalLinks
        }
        for range in linksMap.keys {
            str.setCTForegroundColor(linkColor, for: range)
        }
        
        let framesetter = CTFramesetterCreateWithAttributedString(str as CFAttributedString)
        var textSize = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, .zero, nil, size, nil)
        textSize.height = min(font.lineHeight * CGFloat(maxLineCount), ceil(textSize.height))
        
        return (framesetter, linksMap, textSize)
    }
    
    private func typeset() {
        guard !text.isEmpty else {
            content = nil
            textSize = .zero
            invalidateIntrinsicContentSize()
            setNeedsDisplay()
            return
        }
        let layoutSize = CGSize(width: bounds.width, height: UIView.layoutFittingExpandedSize.height)
        let (framesetter, linksMap, textSize) = frameset(size: layoutSize)
        self.textSize = textSize
        
        let frameSize = CGSize(width: layoutSize.width, height: textSize.height)
        let path = CGPath(rect: CGRect(origin: .zero, size: frameSize), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, .zero, path, nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        let lineWidths = lines.map{ ceil(CTLineGetBoundsWithOptions($0, []).size.width) }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, .zero, &origins)
        origins = origins.map(round)
        switch self.textAlignment {
        case .left:
            break
        case .center:
            for (index, origin) in origins.enumerated() {
                origins[index] = CGPoint(x: max(0, (layoutSize.width - lineWidths[index]) / 2),
                                         y: origin.y)
            }
        }
        
        let clampedLines = Array(lines.prefix(maxLineCount))
        let clampedOrigins = Array(origins.prefix(maxLineCount))
        
        let links = self.links(fromLinksMap: linksMap, forLines: clampedLines, lineOrigins: origins)
        content = Content(lines: clampedLines, lineOrigins: clampedOrigins, links: links)
        
        invalidateIntrinsicContentSize()
        setNeedsDisplay()
    }
    
    private func links(fromLinksMap linksMap: [NSRange: URL], forLines lines: [CTLine], lineOrigins: [CGPoint]) -> [Link] {
        var links = [Link]()
        for link in linksMap {
            let linkRects: [CGRect] = lines.enumerated().compactMap({ (index, line) -> CGRect? in
                let lineOrigin = lineOrigins[index]
                let cfLineRange = CTLineGetStringRange(line)
                let lineRange = NSRange(cfRange: cfLineRange)
                if let intersection = lineRange.intersection(link.key) {
                    return line.frame(forRange: intersection, lineOrigin: lineOrigin)
                } else {
                    return nil
                }
            })
            var path: UIBezierPath?
            for linkRect in linkRects {
                let newPath = UIBezierPath(roundedRect: linkRect, cornerRadius: linkBackgroundCornerRadius)
                if path != nil {
                    path!.append(newPath)
                } else {
                    path = newPath
                }
            }
            if let path = path {
                links += linkRects.map{ Link(hitFrame: $0, backgroundPath: path, url: link.value) }
            }
        }
        return links
    }
    
}
