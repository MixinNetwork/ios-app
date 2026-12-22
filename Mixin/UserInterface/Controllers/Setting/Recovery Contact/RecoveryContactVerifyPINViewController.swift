import UIKit

final class RecoveryContactVerifyPINViewController: FullscreenPINValidationViewController {
    
    override func pinIsVerified(pin: String) {
        let vc = RecoveryContactSelectorViewController(session: session, pin: pin)
        navigationController?.pushViewController(vc, animated: true)
    }
    
}
