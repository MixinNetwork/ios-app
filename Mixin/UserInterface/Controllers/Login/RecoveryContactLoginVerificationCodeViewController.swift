import UIKit
import MixinClient

final class RecoveryContactLoginVerificationCodeViewController: LoginVerificationCodeViewController {
    
    private let identityNumber: String
    
    init(context: MobileNumberLoginContext, identityNumber: String) {
        self.identityNumber = identityNumber
        super.init(context: context)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        titleLabel.text = R.string.localizable.setting_emergency_send_code(identityNumber)
        resendButton.isHidden = true
    }
    
    override func verify(
        code: String,
        registrationID: Int,
        sessionPublicKey: Ed25519PublicKey,
    ) async throws -> Account {
        let id = context.verificationID
        let account = try await client.http.emergencyVerifications(
            id: id,
            code: code,
            sessionPublicKey: sessionPublicKey,
            registrationID: registrationID,
        )
        HomeViewController.showChangePhoneNumberTips = true
        return account
    }
    
}

extension RecoveryContactLoginVerificationCodeViewController: Captcha.Reporting {
    
    var reportingContent: (event: EventReporting.Event, type: String?) {
        (event: .loginCAPTCHA, type: "recovery_contact")
    }
    
}
