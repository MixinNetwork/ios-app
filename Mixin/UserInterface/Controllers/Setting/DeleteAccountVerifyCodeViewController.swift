import UIKit
import MixinClient

final class DeleteAccountVerifyCodeViewController: VerificationCodeViewController {
    
    private var context: DeleteAccountContext
    
    private lazy var captcha = Captcha(viewController: self, logger: session.client.logs.login)
    
    private let session: SignedInSession
    
    init(session: SignedInSession, context: DeleteAccountContext) {
        self.session = session
        self.context = context
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        titleLabel.text = R.string.localizable.landing_validation_title(context.phoneNumber)
    }
    
    override func verificationCodeFieldEditingChanged(_ sender: Any) {
        let code = verificationCodeField.text
        let codeCountMeetsRequirement = code.count == verificationCodeField.numberOfDigits
        continueButton.isHidden = !codeCountMeetsRequirement
        if !isBusy && codeCountMeetsRequirement {
            verifyCode()
        }
    }
    
    override func continueAction(_ sender: Any) {
        verifyCode()
    }
    
    override func requestVerificationCode(captchaToken token: CaptchaToken?) {
        Task {
            do {
                let verification = try await session.client.http.requestPhoneVerification(
                    phone: context.phoneNumber,
                    purpose: VerificationPurpose.deactivate.rawValue,
                    salt: nil,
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

extension DeleteAccountVerifyCodeViewController {
    
    private func verifyCode() {
        isBusy = true
        verificationCodeField.resignFirstResponder()
        let code = verificationCodeField.text
        Task {
            do {
                try await session.client.http.verifyDeactivation(verificationID: context.verificationID, code: code)
                let window = DeleteAccountConfirmWindow(session: session, verificationID: context.verificationID)
                present(window, animated: true)
            } catch {
                verificationCodeField.clear()
                let description = await PINVerificationFailureHandler.handle(error: error, client: session.client)
                alert(description, cancelHandler: { [weak self] _ in
                    self?.verificationCodeField.becomeFirstResponder()
                })
            }
            self.isBusy = false
        }
    }
    
}
