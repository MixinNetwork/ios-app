import UIKit
import MixinClient

class RemoveRecoveryContactValidationViewController: PINValidationViewController {
    
    override func viewDidLoad() {
        super.viewDidLoad()
        descriptionLabel.text = R.string.localizable.setting_emergency_pin_tip()
    }
    
    override func validate(pin: String) {
        let client = session.client
        Task {
            do {
                let account = try await session.tip.encrypt(pin: pin, body: .removeEmergencyContact()) { encryptedPIN, _ in
                    try await client.http.removeEmergencyContact(encryptedPIN: encryptedPIN)
                }
                try await client.updateAccount(account)
                loadingIndicator.stopAnimating()
                EventReporting.updateRecoveryContact(account.hasEmergencyContact)
                if let navigationController = UIApplication.shared.homeNavigationController {
                    var viewControllers = navigationController.viewControllers
                    if viewControllers.last is ViewRecoveryContactViewController {
                        viewControllers.removeLast()
                    }
                    navigationController.setViewControllers(viewControllers, animated: false)
                }
                dismiss(animated: true, completion: nil)
            } catch {
                await showFailure(error)
            }
        }
    }
    
}
