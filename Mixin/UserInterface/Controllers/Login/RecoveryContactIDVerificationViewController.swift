import UIKit
import MixinClient

final class RecoveryContactIDVerificationViewController: LoginInfoInputViewController {
    
    var context: MobileNumberLoginContext
    
    init(context: MobileNumberLoginContext) {
        self.context = context
        super.init(style: .primary)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        titleLabel.text = R.string.localizable.enter_your_emergency_contact_mixin_id()
        textField.textAlignment = .center
        textField.keyboardType = .numberPad
        textField.delegate = self
        textField.becomeFirstResponder()
        editingChangedAction(self)
    }
    
    override func continueToNext(_ sender: Any) {
        continueButton.isBusy = true
        var context = self.context
        let identityNumber = self.trimmedText
        let phoneNumber = context.phoneNumber
        Task { [weak self] in
            do {
                let response = try await context.client.http.emergencyVerifications(
                    phoneNumber: phoneNumber,
                    identityNumber: identityNumber,
                )
                context.verificationID = response.id
                let vc = RecoveryContactLoginVerificationCodeViewController(context: context, identityNumber: identityNumber)
                self?.navigationController?.pushViewController(vc, animated: true)
            } catch {
                context.client.logs.login.error(category: "RecoveryContactIDVerification", message: "Failed: \(error)")
                self?.alert(error.localizedDescription)
            }
            self?.continueButton.isBusy = false
        }
    }
    
}

extension RecoveryContactIDVerificationViewController: UITextFieldDelegate {
    
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        return string.allSatisfy { $0.isASCII && $0.isNumber }
    }
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if !continueButton.isHidden {
            continueToNext(textField)
        }
        return false
    }
    
}
