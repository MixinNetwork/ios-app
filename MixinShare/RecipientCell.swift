import UIKit
import SDWebImage
import MixinClient

final class RecipientCell: UITableViewCell {
    
    static let prosperityBadge: SDAnimatedImage? = {
        guard let url = R.file.user_membership_prosperityJson.url(),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let scale = UIScreen.main.scale
        let size = CGSize(width: 18 * scale, height: 18 * scale)
        return SDAnimatedImage(data: data, scale: scale, options: [.decodeThumbnailPixelSize: size])
    }()
    
    @IBOutlet weak var avatarImageView: UIImageView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var badgeImageView: SDAnimatedImageView!
    
    override func awakeFromNib() {
        super.awakeFromNib()
        selectedBackgroundView = UIView(frame: bounds)
        selectedBackgroundView?.backgroundColor = R.color.background_selection()
        avatarImageView.layer.cornerRadius = avatarImageView.bounds.width / 2
    }
    
    func render(conversation: RecipientSearchItem) {
        titleLabel.text = conversation.name
        avatarImageView.sd_cancelCurrentImageLoad()
        if let user = conversation.user {
            if let url = conversation.avatarURL {
                avatarImageView.sd_setImage(with: url, placeholderImage: R.image.ic_place_holder())
            } else {
                let colors = UIColor.avatarBackgroundColors
                let hash = user.userID.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % colors.count }
                let bounds = avatarImageView.bounds
                avatarImageView.image = UIGraphicsImageRenderer(bounds: bounds).image { context in
                    colors[hash].setFill()
                    context.fill(bounds)
                    let initial = String(conversation.name.prefix(1)).uppercased() as NSString
                    let style: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 22),
                        .foregroundColor: UIColor.white,
                    ]
                    let size = initial.size(withAttributes: style)
                    let origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
                    initial.draw(at: origin, withAttributes: style)
                }
            }
            switch user.membership?.unexpiredPlan {
            case .advance:
                badgeImageView.image = R.image.membership_advance_small()
            case .elite:
                badgeImageView.image = R.image.membership_elite_small()
            case .prosperity:
                badgeImageView.image = Self.prosperityBadge
            case nil where user.isVerified:
                badgeImageView.image = R.image.badge_user_verified_small()
            case nil:
                badgeImageView.image = user.isBot ? R.image.badge_app_small() : nil
            }
        } else {
            let placeholder = R.image.ic_conversation_group()
            if let url = conversation.avatarURL, url.isFileURL {
                avatarImageView.image = UIImage(contentsOfFile: url.path) ?? placeholder
            } else {
                avatarImageView.sd_setImage(with: conversation.avatarURL, placeholderImage: placeholder)
            }
            badgeImageView.image = R.image.group_indicator_small()
        }
        badgeImageView.isHidden = badgeImageView.image == nil
    }
    
}
