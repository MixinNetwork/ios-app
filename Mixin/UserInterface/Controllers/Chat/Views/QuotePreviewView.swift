import MixinFoundation
import SDWebImage
import UIKit
import MessagingEngine
import MixinClient

final class QuotePreviewView: UIView, XibDesignable {
    
    @IBOutlet weak var indicatorView: UIView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var iconImageView: UIImageView!
    @IBOutlet weak var subtitleLabel: UILabel!
    @IBOutlet weak var contentImageWrapperView: UIView!
    @IBOutlet weak var avatarImageView: AvatarImageView!
    @IBOutlet weak var imageView: UIImageView!
    @IBOutlet weak var dismissButton: UIButton!
    
    private var isXibLoaded = false
    
    var contentEdgeInsets: UIEdgeInsets {
        if #available(iOS 26, *) {
            return UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 8)
        } else {
            return .zero
        }
    }
    
    var dismissAction: (() -> Void)?
    
    @IBAction func dismissAction(_ sender: Any) {
        dismissAction?()
    }
    
    func updateFonts(_ fonts: MessageFontSet.Snapshot) {
        titleLabel?.font = fonts.quoteTitle
        subtitleLabel?.font = fonts.normalQuoteSubtitle
    }
    
    func render(
        message: MessageItem,
        contentImageThumbnail: UIImage?,
        attachments: AttachmentStorageLocation,
        fonts: MessageFontSet.Snapshot,
    ) {
        if !isXibLoaded {
            let contentView = loadXib()
            if #available(iOS 26, *) {
                backgroundColor = .clear
                contentView?.backgroundColor = .clear
            }
            isXibLoaded = true
            dismissButton.imageView?.contentMode = .center
        }
        updateFonts(fonts)
        avatarImageView.prepareForReuse()
        imageView.sd_cancelCurrentImageLoad()
        imageView.image = nil
        let tintColor = UIColor.usernameColors[message.userId.positiveHashCode() % UIColor.usernameColors.count]
        indicatorView.backgroundColor = tintColor
        if #available(iOS 26, *) {
            indicatorView.layer.cornerRadius = 2
            indicatorView.layer.masksToBounds = true
        }
        titleLabel.text = message.userFullName
        titleLabel.textColor = tintColor
        subtitleLabel.text = message.quoteSubtitle
        
        if message.category.hasSuffix("_CONTACT") {
            contentImageWrapperView.isHidden = false
            avatarImageView.isHidden = false
            imageView.isHidden = true
        } else if ["_STICKER", "_IMAGE", "_VIDEO", "_LIVE"].contains(where: message.category.hasSuffix) {
            contentImageWrapperView.isHidden = false
            avatarImageView.isHidden = true
            imageView.isHidden = false
            if message.category.hasSuffix("_STICKER") || message.category.hasSuffix("_LIVE") {
                imageView.contentMode = .scaleAspectFit
            } else {
                imageView.contentMode = .scaleAspectFill
            }
        } else {
            contentImageWrapperView.isHidden = true
        }
        
        if message.category.hasSuffix("_STICKER") {
            if let assetUrl = message.assetUrl {
                let url = URL(string: assetUrl)
                let context: [SDWebImageContextOption: Any]? = message.isStickerAdded == true ? [.customManager: StickerStore.manager] : nil
                imageView.sd_setImage(with: url, placeholderImage: contentImageThumbnail, context: context)
            }
        } else if message.category.hasSuffix("_IMAGE") {
            if let mediaUrl = message.mediaUrl, !mediaUrl.isEmpty {
                let url = attachments.fileURL(for: .photos, filename: mediaUrl)
                imageView.sd_setImage(with: url, placeholderImage: contentImageThumbnail, context: localImageContext)
            } else {
                imageView.image = contentImageThumbnail
            }
        } else if message.category.hasSuffix("_VIDEO") {
            imageView.image = contentImageThumbnail
        } else if message.category.hasSuffix("_LIVE") {
            if let thumbUrl = message.thumbUrl {
                imageView.sd_setImage(with: URL(string: thumbUrl))
            }
        } else if message.category.hasSuffix("_CONTACT") {
            avatarImageView.setImage(with: message.sharedUserAvatarUrl ?? "",
                                     userId: message.sharedUserId ?? "",
                                     name: message.sharedUserFullName ?? "")
        }
        UIView.performWithoutAnimation {
            iconImageView.image = MessageCategory.iconImage(forMessageCategoryString: message.category)
            iconImageView.isHidden = (iconImageView.image == nil)
        }
    }
    
}
