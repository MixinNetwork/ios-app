import UIKit
import Foundation
import MixinClient

class AppCardV1MessageViewModel: DetailInfoMessageViewModel {
    
    override class var bubbleImageSet: BubbleImageSet.Type {
        LightRightBubbleImageSet.self
    }
    
    static let contentTopOffset: CGFloat = 1
    static let inlineBottomSpacing: CGFloat = 12
    static let timeLeadingSpacing: CGFloat = 10
    static let timeTopSpacing: CGFloat = 4
    
    let buttonsLeadingMargin: CGFloat = 4
    let buttonsTrailingMargin: CGFloat = 0
    
    let content: AppCardData.V1Content
    let buttonsViewModel: AppButtonGroupViewModel
    
    private(set) var leadingConstant: CGFloat = 0
    private(set) var trailingConstant: CGFloat = 0
    private(set) var previewFrame: CGRect = .zero
    
    init(message: MessageItem, fonts: MessageFontSet.Snapshot, content: AppCardData.V1Content) {
        self.content = content
        buttonsViewModel = AppButtonGroupViewModel(font: fonts.appButtonTitle)
        super.init(message: message, fonts: fonts)
        self.thumbnail = content.cover?.thumbnail()
    }
    
    override func layout(width: CGFloat, style: Style) {
        if style.contains(.received) {
            leadingConstant = 9
            trailingConstant = -2
        } else {
            leadingConstant = 2
            trailingConstant = -9
        }
        super.layout(width: width, style: style)
        
        let contentWidth: CGFloat = min(340, max(240, round(width * 3 / 4)))
        let cardContentWidth = contentWidth - leadingConstant + trailingConstant
        let cardMetrics = AppCardV1MessageCell.CardContentView.layoutMetrics(
            for: content,
            width: cardContentWidth,
            fonts: fonts,
        )
        let fullnameHeight: CGFloat = style.contains(.fullname) ? fullnameFrame.height : 0
        let x: CGFloat
        if style.contains(.received) {
            x = Self.bubbleMargin.leading
        } else {
            x = width - Self.bubbleMargin.leading - contentWidth
        }
        backgroundImageFrame = CGRect(x: x, y: fullnameHeight, width: contentWidth, height: 0)
        layoutDetailInfo(backgroundImageFrame: backgroundImageFrame)
        
        let canPlaceTimeInline: Bool
        if let lastTextLineWidth = cardMetrics.lastTextLineWidth {
            let lastLineMaxX = x
                + leadingConstant
                + AppCardV1MessageCell.CardContentView.labelLayoutMargins.left
                + lastTextLineWidth
            let detailInfoMinX = [timeFrame, encryptedIconFrame, forwarderFrame, pinnedIconFrame]
                .filter { $0.width > 0 }
                .map(\.minX)
                .min() ?? timeFrame.minX
            canPlaceTimeInline = lastLineMaxX + Self.timeLeadingSpacing <= detailInfoMinX
        } else {
            canPlaceTimeInline = false
        }
        
        let bottomHeight: CGFloat = if canPlaceTimeInline {
            Self.inlineBottomSpacing
        } else {
            Self.timeTopSpacing + timeFrame.height + timeMargin.bottom
        }
        let contentHeight: CGFloat = Self.contentTopOffset + cardMetrics.height + bottomHeight
        backgroundImageFrame.size.height = contentHeight
        layoutDetailInfo(backgroundImageFrame: backgroundImageFrame)
        layoutQuotedMessageIfPresent()
        
        buttonsViewModel.layout(lineWidth: contentWidth - buttonsLeadingMargin - buttonsTrailingMargin,
                                contents: content.actions.map(\.label))
        cellHeight = fullnameHeight
            + backgroundImageFrame.height
            + buttonsViewModel.buttonGroupFrame.height
            + bottomSeparatorHeight
        previewFrame = {
            var buttonsFrame = buttonsViewModel.buttonGroupFrame
            buttonsFrame.origin = CGPoint(x: backgroundImageFrame.origin.x, y: backgroundImageFrame.maxY)
            return backgroundImageFrame.union(buttonsFrame)
        }()
    }
    
}

extension AppCardData.V1Content.Cover {
    
    func thumbnail() -> UIImage? {
        switch self {
        case .plain:
            nil
        case .rich(let cover):
            UIImage(blurHash: cover.thumbnail, size: .blurHashThumbnail)
        }
    }
    
}
