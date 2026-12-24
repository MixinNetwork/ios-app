import UIKit
import MixinClient

extension User.Membership.Plan {
    
    var contactBadge: UIImage? {
        switch self {
        case .advance:
            R.image.membership_advance_small()
        case .elite:
            R.image.membership_elite_small()
        case .prosperity:
            UserBadgeIcon.smallProsperityImage
        }
    }
    
}
