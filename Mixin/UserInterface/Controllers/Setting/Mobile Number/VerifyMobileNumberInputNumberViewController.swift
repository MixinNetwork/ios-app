import UIKit
import MixinFoundation
import MixinClient

final class VerifyMobileNumberInputNumberViewController: MobileNumberViewController {
    
    private enum AccountError: Error {
        case invalidAnonymousSalt
    }
    
    private var context: MobileNumberVerificationContext
    
    private lazy var captcha = Captcha(viewController: self, logger: session.client.logs.login)
    
    private let session: SignedInSession
    
    init(session: SignedInSession, context: MobileNumberVerificationContext) {
        self.session = session
        self.context = context
        super.init(style: .primary)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        actionStackView.snp.makeConstraints { make in
            make.top.equalTo(declarationTextView.snp.bottom).offset(44)
        }
        switch context.intent {
        case .periodicVerification:
            callingCodeButton.isUserInteractionEnabled = false
            textField.isUserInteractionEnabled = false
            Task {
                let account = await session.client.account
                assert(!account.isAnonymous, "No periodic verification for anonymous numbers")
                if let number = account.phone {
                    let text = (textField.text ?? "") as NSString
                    let range = NSRange(location: 0, length: text.length)
                    _ = textField(textField, shouldChangeCharactersIn: range, replacementString: number)
                }
            }
        case .addMobileNumber, .changeMobileNumber:
            textField.becomeFirstResponder()
        }
    }
    
    override func continueToNext(_ sender: Any) {
        switch context.intent {
        case .periodicVerification:
            performVerification()
        case .addMobileNumber, .changeMobileNumber:
            let message = R.string.localizable.text_confirm_send_code(fullNumber(withSpacing: true))
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: R.string.localizable.change(), style: .cancel, handler: nil))
            alert.addAction(UIAlertAction(title: R.string.localizable.confirm(), style: .default, handler: { _ in
                self.performVerification()
            }))
            present(alert, animated: true, completion: nil)
        }
    }
    
    override func updateViews(with country: Country) {
        super.updateViews(with: country)
        switch context.intent {
        case .periodicVerification:
            titleLabel.text = R.string.localizable.confirm_your_mobile_number()
        case .addMobileNumber:
            titleLabel.text = R.string.localizable.enter_your_phone_number()
        case .changeMobileNumber:
            if country == .anonymous {
                titleLabel.text = R.string.localizable.enter_new_anonymous_number()
            } else {
                titleLabel.text = R.string.localizable.enter_new_phone_number()
            }
        }
    }
    
    private func performVerification() {
        continueButton.isBusy = true
        context.newNumber = fullNumber(withSpacing: false)
        context.newNumberRepresentation = fullNumber(withSpacing: true)
        Task { [pin = context.pin, tip = session.tip, weak self] in
            do {
                let base64Salt: String
                do {
                    base64Salt = try await tip.pinTokenEncryptedSaltForPhoneVerification(pin: pin)
                } catch TIP.Error.invalidAnonymousSalt {
                    throw AccountError.invalidAnonymousSalt
                }
                await MainActor.run {
                    self?.requestVerificationCode(base64Salt: base64Salt, captchaToken: nil)
                }
            } catch {
                await MainActor.run {
                    guard let self else {
                        return
                    }
                    self.alert(error.localizedDescription)
                    self.continueButton.isBusy = false
                }
            }
        }
    }
    
    private func requestVerificationCode(base64Salt: String, captchaToken token: CaptchaToken?) {
        var context = self.context
        Task {
            do {
                let verification = try await session.client.http.requestPhoneVerification(
                    phone: context.newNumber,
                    purpose: context.intent.verificationPurpose.rawValue,
                    salt: base64Salt,
                    captchaParameters: token?.asVerificationParameters(),
                )
                context.verificationID = verification.id
                context.base64Salt = base64Salt
                let oneTimeCode = VerifyMobileNumberOneTimeCodeViewController(session: session, context: context)
                self.navigationController?.pushViewController(oneTimeCode, animated: true)
                self.continueButton.isBusy = false
            } catch let HTTPClient.HTTPClientError.response(error) where error == .requiresCaptcha {
                self.captcha.validate(errorDescription: error.description) { [weak self] (result) in
                    switch result {
                    case .success(let token):
                        self?.requestVerificationCode(base64Salt: base64Salt, captchaToken: token)
                    default:
                        self?.continueButton.isBusy = false
                    }
                }
            } catch {
                self.alert(error.localizedDescription)
                self.continueButton.isBusy = false
            }
        }
    }
    
}
