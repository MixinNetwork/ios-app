import UIKit
import MixinServices

final class MembershipCell: UITableViewCell {
    
    protocol Delegate: AnyObject {
        func membershipCellDidSelectRenewPlan(_ cell: MembershipCell)
        func membershipCellDidSelectViewPlan(_ cell: MembershipCell)
    }
    
    @IBOutlet weak var contentStackView: UIStackView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var membershipStackView: UIStackView!
    @IBOutlet weak var membershipLabel: UILabel!
    @IBOutlet weak var badgeImageView: UIImageView!
    @IBOutlet weak var expirationLabel: UILabel!
    @IBOutlet weak var renewPlanButton: UIButton!
    @IBOutlet weak var viewPlanButton: UIButton!
    
    weak var delegate: Delegate?
    
    override func awakeFromNib() {
        super.awakeFromNib()
        contentStackView.setCustomSpacing(14, after: membershipStackView)
        titleLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        expirationLabel.setFont(
            scaledFor: .systemFont(ofSize: 14),
            adjustForContentSize: true
        )
        renewPlanButton.titleLabel?.adjustsFontForContentSizeCategory = true
        viewPlanButton.titleLabel?.adjustsFontForContentSizeCategory = true
        titleLabel.text = R.string.localizable.membership_plan()
    }
    
    func load(plan: User.Membership.Plan, expiredAt: Date) {
        switch plan {
        case .advance:
            membershipLabel.text = R.string.localizable.membership_advance()
            badgeImageView.image = R.image.membership_advance_large()
        case .elite:
            membershipLabel.text = R.string.localizable.membership_elite()
            badgeImageView.image = R.image.membership_elite_large()
        case .prosperity:
            membershipLabel.text = R.string.localizable.membership_prosperity()
            badgeImageView.image = UserBadgeIcon.largeProsperityImage
        }
        let date = DateFormatter.dateSimple.string(from: expiredAt)
        let remaining = expiredAt.timeIntervalSinceNow
        let expired = remaining <= 0
        let showRenew = remaining <= 14 * 24 * 60 * 60
        expirationLabel.text = expired ? R.string.localizable.expired_on(date) : R.string.localizable.expires_on(date)
        expirationLabel.textColor = showRenew ? R.color.error_red() : R.color.text_secondary()
        renewPlanButton.isHidden = !showRenew
        viewPlanButton.isHidden = expired
        var attributes = AttributeContainer()
        attributes.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 16, weight: .medium))
        attributes.foregroundColor = .white
        renewPlanButton.configuration?.attributedTitle = AttributedString(R.string.localizable.renew_plan(), attributes: attributes)
        attributes.foregroundColor = showRenew ? R.color.theme() : .white
        viewPlanButton.configuration?.background.backgroundColor = showRenew ? R.color.background_secondary() : R.color.theme()
        viewPlanButton.configuration?.attributedTitle = AttributedString(R.string.localizable.view_plan(), attributes: attributes)
    }
    
    @IBAction func renewPlan(_ sender: Any) {
        delegate?.membershipCellDidSelectRenewPlan(self)
    }
    
    @IBAction func viewPlan(_ sender: Any) {
        delegate?.membershipCellDidSelectViewPlan(self)
    }
    
}
