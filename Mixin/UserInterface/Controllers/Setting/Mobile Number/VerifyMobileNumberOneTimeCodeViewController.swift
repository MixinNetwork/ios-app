import UIKit
import MixinClient

class VerifyMobileNumberOneTimeCodeViewController: VerificationCodeViewController {
    
    private var context: MobileNumberVerificationContext
    
    private lazy var captcha = Captcha(viewController: self, logger: session.client.logs.login)
    
    private let session: SignedInSession
    
    init(session: SignedInSession, context: MobileNumberVerificationContext) {
        self.session = session
        self.context = context
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        titleLabel.text = R.string.localizable.landing_validation_title(context.newNumberRepresentation)
    }
    
    override func verificationCodeFieldEditingChanged(_ sender: Any) {
        let code = verificationCodeField.text
        let codeCountMeetsRequirement = code.count == verificationCodeField.numberOfDigits
        continueButton.isHidden = !codeCountMeetsRequirement
        if !isBusy && codeCountMeetsRequirement {
            verifyPhoneNumber()
        }
    }
    
    override func continueAction(_ sender: Any) {
        verifyPhoneNumber()
    }
    
    private func verifyPhoneNumber() {
        let code = verificationCodeField.text
        let context = self.context
        let popBackAction = UIAlertAction(
            title: R.string.localizable.ok(),
            style: .default
        ) { _ in
            guard let navigationController = self.navigationController else {
                return
            }
            var viewControllers = navigationController.viewControllers
            switch context.intent {
            case .addMobileNumber, .changeMobileNumber:
                if let recoveryKit = viewControllers.last(where: { $0 is RecoveryKitViewController }) {
                    navigationController.popToViewController(recoveryKit, animated: true)
                } else {
                    fallthrough
                }
            case .periodicVerification:
                let index = viewControllers.firstIndex(where: { controller in
                    controller is VerifyMobileNumberInputNumberViewController
                })
                if let index {
                    viewControllers.removeLast(viewControllers.count - index)
                    navigationController.setViewControllers(viewControllers, animated: true)
                } else {
                    navigationController.popToRootViewController(animated: true)
                }
            }
        }
        isBusy = true
        let client = session.client
        Task {
            do {
                let account = try await session.tip.encrypt(
                    pin: context.pin,
                    body: .updatePhoneNumber(verificationID: context.verificationID, code: code),
                ) { encryptedPIN, _ in
                    try await client.http.verifyPhoneNumber(
                        verificationID: context.verificationID,
                        purpose: context.intent.verificationPurpose.rawValue,
                        code: code,
                        encryptedPIN: encryptedPIN,
                        salt: context.base64Salt,
                    )
                }
                try await client.secrets { try $0.removeData(for: .tipEncryptedSalt) }
                try await client.updateAccount(account)
                self.verificationCodeField.resignFirstResponder()
                let alert: UIAlertController
                switch self.context.intent {
                case .periodicVerification:
                    alert = UIAlertController(
                        title: R.string.localizable.verification_successful(),
                        message: R.string.localizable.sms_verified_description(),
                        preferredStyle: .alert
                    )
                case .addMobileNumber:
                    alert = UIAlertController(
                        title: R.string.localizable.mobile_number_added(),
                        message: R.string.localizable.mobile_number_added_description(),
                        preferredStyle: .alert
                    )
                    EventReporting.report(event: .addPhoneEnd)
                case .changeMobileNumber:
                    alert = UIAlertController(
                        title: R.string.localizable.mobile_number_changed(),
                        message: R.string.localizable.sms_verified_description(),
                        preferredStyle: .alert
                    )
                }
                alert.addAction(popBackAction)
                self.present(alert, animated: true)
            } catch {
                isBusy = false
                verificationCodeField.clear()
                alert(await PINVerificationFailureHandler.handle(error: error, client: client))
            }
        }
    }
    
    override func requestVerificationCode(captchaToken token: CaptchaToken?) {
        Task {
            do {
                let verification = try await session.client.http.requestPhoneVerification(
                    phone: context.newNumber,
                    purpose: context.intent.verificationPurpose.rawValue,
                    salt: context.base64Salt,
                    captchaParameters: token?.asVerificationParameters(),
                )
                self.context.verificationID = verification.id
                self.resendButton.isBusy = false
                self.resendButton.beginCountDown(self.resendInterval)
            } catch let HTTPClient.HTTPClientError.response(error) where error == .requiresCaptcha {
                self.captcha.validate(errorDescription: error.description) { [weak self] (result) in
                    switch result {
                    case .success(let token):
                        self?.requestVerificationCode(captchaToken: token)
                    default:
                        self?.resendButton.isBusy = false
                    }
                }
            } catch {
                self.alert(error.localizedDescription)
                self.resendButton.isBusy = false
            }
        }
    }
    
}
