import UIKit
import os
import MixinClient

final class MessageFontSet: NSObject, Sendable {
    
    static let didChange = Notification.Name("one.mixin.chat.fontSizeDidChange")
    
    private static let chatFontSizeScaledMap: [ChatFontSize: [CGFloat: CGFloat]] = [
        .extraSmall:        [11: 10, 12: 10, 13: 11, 14: 12, 15: 13, 16: 14, 17: 15, 20: 17],
        .small:             [11: 10, 12: 11, 13: 12, 14: 13, 15: 14, 16: 15, 17: 15, 20: 18],
        .medium:            [11: 11, 12: 11, 13: 12, 14: 13, 15: 14, 16: 15, 17: 16, 20: 19],
        .regular:           [11: 11, 12: 12, 13: 13, 14: 14, 15: 15, 16: 16, 17: 17, 20: 20],
        .large:             [11: 12, 12: 13, 13: 14, 14: 15, 15: 16, 16: 17, 17: 19, 20: 22],
        .extraLarge:        [11: 13, 12: 14, 13: 15, 14: 17, 15: 18, 16: 19, 17: 20, 20: 24],
        .extraExtraLarge:   [11: 15, 12: 16, 13: 17, 14: 18, 15: 20, 16: 21, 17: 22, 20: 26],
    ]
    
    private let storage: OSAllocatedUnfairLock<Snapshot>
    
    var current: Snapshot {
        storage.withLock { $0 }
    }
    
    init(customSize: ChatFontSize?) {
        storage = OSAllocatedUnfairLock(initialState: Snapshot(customSize: customSize))
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(contentSizeCategoryDidChange),
            name: UIContentSizeCategory.didChangeNotification,
            object: nil,
        )
    }
    
    @MainActor
    func update(customSize: ChatFontSize?) {
        let snapshot = Snapshot(customSize: customSize)
        storage.withLock { $0 = snapshot }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
    
    @MainActor
    @objc private func contentSizeCategoryDidChange() {
        if current.customSize == nil {
            update(customSize: nil)
        }
    }
    
    // Keep background layout and cell rendering on the same fonts across size changes.
    final class Snapshot: Sendable {
        
        let customSize: ChatFontSize?
        let time: UIFont
        let transcriptDigest: UIFont
        let fullname: UIFont
        let normalContent: UIFont
        let systemMessage: UIFont
        let appButtonTitle: UIFont
        let appCardV1Title: UIFont
        let quoteTitle: UIFont
        let inputPlaceholder: UIFont
        let normalQuoteSubtitle: UIFont
        let cardTitle: UIFont
        let cardSubtitle: UIFont
        let mapName: UIFont
        let mapAddress: UIFont
        let transferAmount: UIFont
        let recalledQuoteSubtitle: UIFont
        let recalledContent: UIFont
        
        init(customSize: ChatFontSize?) {
            self.customSize = customSize
            let sizes = customSize.flatMap { chatFontSizeScaledMap[$0] }
            func scaled(_ font: UIFont) -> UIFont {
                if let size = sizes?[font.pointSize] {
                    return font.withSize(size)
                }
                return UIFontMetrics.default.scaledFont(for: font)
            }
            
            time = scaled(.systemFont(ofSize: 11, weight: .light))
            transcriptDigest = scaled(.systemFont(ofSize: 12, weight: .regular))
            fullname = scaled(.systemFont(ofSize: 14, weight: .regular))
            normalContent = scaled(.systemFont(ofSize: 16, weight: .regular))
            systemMessage = scaled(.systemFont(ofSize: 14, weight: .regular))
            appButtonTitle = scaled(.systemFont(ofSize: 14, weight: .medium))
            appCardV1Title = scaled(.systemFont(ofSize: 16, weight: .medium))
            quoteTitle = scaled(.systemFont(ofSize: 15, weight: .regular))
            inputPlaceholder = scaled(.systemFont(ofSize: 13, weight: .regular))
            normalQuoteSubtitle = scaled(.systemFont(ofSize: 13, weight: .light))
            cardTitle = scaled(.systemFont(ofSize: 17, weight: .regular))
            cardSubtitle = scaled(.systemFont(ofSize: 16, weight: .regular))
            mapName = scaled(.systemFont(ofSize: 15, weight: .regular))
            mapAddress = scaled(.systemFont(ofSize: 13, weight: .regular))
            transferAmount = scaled(.systemFont(ofSize: 20, weight: .regular))
            let subtitle = UIFont.systemFont(ofSize: 13, weight: .light).fontDescriptor.withMatrix(.italic)
            recalledQuoteSubtitle = scaled(UIFont(descriptor: subtitle, size: 13))
            let content = UIFont.systemFont(ofSize: 16).fontDescriptor.withMatrix(.italic)
            recalledContent = scaled(UIFont(descriptor: content, size: 16))
        }
        
    }
    
}
