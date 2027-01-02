import MixinClient
import UIKit

class ShowRecoveryContactValidationViewController: PINValidationViewController {
    
    override func viewDidLoad() {
        super.viewDidLoad()
        descriptionLabel.text = R.string.localizable.setting_emergency_pin_tip()
    }
    
    override func validate(pin: String) {
        let client = session.client
        Task {
            do {
                let user = try await session.tip.encrypt(pin: pin, body: .readEmergencyContact()) { encryptedPIN, _ in
                    try await client.http.emergencyContact(encryptedPIN: encryptedPIN)
                }
                loadingIndicator.stopAnimating()
                dismiss(animated: true) { [session] in
                    let vc = RecoveryContactViewController(session: session, user: user)
                    UIApplication.shared.homeNavigationController?.pushViewController(vc, animated: true)
                }
            } catch {
                await showFailure(error)
            }
        }
    }
    
}
