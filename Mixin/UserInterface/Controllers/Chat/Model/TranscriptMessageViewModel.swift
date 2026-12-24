import UIKit
import MixinFoundation
import MessagingEngine
import MixinClient

class TranscriptMessageViewModel: TextMessageViewModel {
    
    static let maxNumberOfDigestLines = 4
    static let transcriptBackgroundMargin = Margin(leading: -6, trailing: -5, top: 4, bottom: 2)
    static let transcriptInterlineSpacing: CGFloat = 4
    
    let contents: [TranscriptLocalContent]
    let digests: [String]
    
    private let transcriptInset = UIEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
    
    private(set) var transcriptBackgroundFrame: CGRect = .zero
    private(set) var transcriptFrame: CGRect = .zero
    
    private var digestsHeight: CGFloat = 0
    
    override var rawContent: String {
        R.string.localizable.transcript()
    }
    
    override var backgroundWidth: CGFloat {
        layoutWidth - DetailInfoMessageViewModel.bubbleMargin.horizontal
    }
    
    override init(message: MessageItem, fonts: MessageFontSet.Snapshot) {
        if let data = message.content?.data(using: .utf8), let contents = try? JSONDecoder.default.decode([TranscriptLocalContent].self, from: data) {
            self.contents = contents
        } else {
            self.contents = []
        }
        self.digests = self.contents
            .prefix(Self.maxNumberOfDigestLines)
            .map(Self.digest(of:))
        super.init(message: message, fonts: fonts)
    }
    
    override func linkRanges(from string: String) -> [Link.Range] {
        []
    }
    
    override func layout(width: CGFloat, style: MessageViewModel.Style) {
        digestsHeight = Self.transcriptBackgroundMargin.vertical
            + CGFloat(digests.count - 1) * Self.transcriptInterlineSpacing
            + CGFloat(digests.count) * fonts.transcriptDigest.lineHeight
            + transcriptInset.vertical
        super.layout(width: width, style: style)
        transcriptBackgroundFrame = CGRect(x: contentLabelFrame.origin.x + Self.transcriptBackgroundMargin.leading,
                                           y: contentLabelFrame.maxY + Self.transcriptBackgroundMargin.top,
                                           width: backgroundWidth - contentAdditionalLeadingMargin - contentMargin.horizontal - Self.transcriptBackgroundMargin.horizontal,
                                           height: digestsHeight - Self.transcriptBackgroundMargin.bottom)
        transcriptFrame = transcriptBackgroundFrame.inset(by: transcriptInset)
    }
    
    override func adjustedContentSize(_ raw: CGSize) -> CGSize {
        return CGSize(width: raw.width, height: raw.height + digestsHeight)
    }
    
}

extension TranscriptMessageViewModel  {
    
    private static func digest(of content: TranscriptLocalContent) -> String {
        var digest: String
        if let username = content.name {
            digest = username + ": "
        } else {
            digest = ""
        }
        switch MessageCategory(rawValue: content.category) {
        case .signalText, .plainText, .encryptedText:
            digest += content.content ?? " "
        case .signalImage, .plainImage, .encryptedImage:
            digest += R.string.localizable.content_photo()
        case .signalVideo, .plainVideo, .encryptedVideo:
            digest += R.string.localizable.content_video()
        case .signalData, .plainData, .encryptedData:
            digest += R.string.localizable.content_file()
        case .signalSticker, .plainSticker, .encryptedSticker:
            digest += R.string.localizable.content_sticker()
        case .signalContact, .plainContact, .encryptedContact:
            digest += R.string.localizable.content_contact()
        case .signalAudio, .plainAudio, .encryptedAudio:
            digest += R.string.localizable.content_audio()
        case .signalLive, .plainLive, .encryptedLive:
            digest += R.string.localizable.content_live()
        case .signalPost, .plainPost, .encryptedPost:
            digest += content.content ?? " "
        case .signalLocation, .plainLocation, .encryptedLocation:
            digest += R.string.localizable.content_location()
        case .appCard:
            if let json = content.content?.data(using: .utf8), let card = try? JSONDecoder.default.decode(AppCardData.self, from: json) {
                digest += "[\(card.digest)]"
            }
        default:
            digest += R.string.localizable.content_unknown()
        }
        return digest
    }
    
}
