import Foundation
import MixinClient
import MixinFoundation

extension Account {
    
    var isPhoneVerificationValid: Bool {
        if let verifiedAt = phoneVerifiedAt,
           let date = Date(rfc3339: verifiedAt)
        {
            -date.timeIntervalSinceNow <= 60 * .day
        } else {
            false
        }
    }
    
    func checkBuyTokenEligibility(
        session: SignedInSession,
        onEligible: () -> Void,
        onVerificationNeeded: (PopupTipViewController) -> Void,
    ) {
        if isAnonymous {
            UserOperationAnalytics.addMobileNumberSource = .buyGuide
            let tip = PopupTipViewController(session: session, tip: .addMobileNumber(.buyToken))
            onVerificationNeeded(tip)
        } else if isPhoneVerificationValid {
            onEligible()
        } else {
            let tip = PopupTipViewController(session: session, tip: .verifyMobileNumber)
            onVerificationNeeded(tip)
        }
    }
    
}
