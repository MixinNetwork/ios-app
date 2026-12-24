import UIKit
import MixinClient

class LoginVerificationCodeViewController: VerificationCodeViewController, LoginAccountHandler {
    
    let client: OnboardingClient
    
    var context: MobileNumberLoginContext
    
    private lazy var captcha = Captcha(viewController: self, logger: client.logs.login)
    
    init(context: MobileNumberLoginContext) {
        self.client = context.client
        self.context = context
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = .customerService(target: self, action: #selector(presentCustomerService(_:)))
        titleLabel.text = R.string.localizable.landing_validation_title(context.displayPhoneNumber)
    }
    
    override func verificationCodeFieldEditingChanged(_ sender: Any) {
        let code = verificationCodeField.text
        let codeCountMeetsRequirement = code.count == verificationCodeField.numberOfDigits
        continueButton.isHidden = !codeCountMeetsRequirement
        if !isBusy && codeCountMeetsRequirement {
            login()
        }
    }
    
    override func continueAction(_ sender: Any) {
        login()
    }
    
    override func requestVerificationCode(captchaToken token: CaptchaToken?) {
        let logger = client.logs.login
        logger.info(category: "LoginVerificationCode", message: "Request code")
        let phoneNumber = context.phoneNumber
        let parameters = token?.asVerificationParameters()
        Task { [weak self, client] in
            do {
                let verification = try await client.http.verifications(
                    phoneNumber: phoneNumber,
                    captchaParameters: parameters,
                )
                guard let self else {
                    return
                }
                context.verificationID = verification.id
                context.hasEmergencyContact = verification.hasEmergencyContact
                resendButton.isBusy = false
                resendButton.beginCountDown(resendInterval)
            } catch let HTTPClient.HTTPClientError.response(error) where error == .requiresCaptcha {
                logger.info(category: "LoginVerificationCode", message: "captcha")
                self?.captcha.validate(errorDescription: error.description) { [weak self] result in
                    switch result {
                    case .success(let token):
                        self?.requestVerificationCode(captchaToken: token)
                    case .cancel, .timedOut:
                        self?.resendButton.isBusy = false
                    }
                }
            } catch {
                logger.error(category: "LoginVerificationCode", message: "Failed: \(error)")
                self?.resendButton.isBusy = false
                guard !MixinClientError.isLifecycleInterruption(error) else {
                    return
                }
                EventReporting.report(event: .errorSessionVerifications, tags: ["source": "login"])
                self?.alert(error.localizedDescription)
            }
        }
    }
    
    func verify(
        code: String,
        registrationID: Int,
        sessionPublicKey: Ed25519PublicKey,
    ) async throws -> Account {
        let id = context.verificationID
        let account = try await client.http.verifications(
            verificationID: id,
            code: code,
            registrationID: registrationID,
            sessionPublicKey: sessionPublicKey,
        )
        if account.hasEmptyName {
            EventReporting.report(event: .signUpAccountCreated)
        }
        return account
    }
    
    private func login() {
        guard !isBusy, !resendButton.isBusy else {
            return
        }
        isBusy = true
        let logger = client.logs.login
        logger.info(category: "LoginVerificationCode", message: "Login")
        resendButton.isUserInteractionEnabled = false
        let code = verificationCodeField.text
        Task {
            do {
                let sessionKey = try Ed25519PrivateKey()
                let registrationID = try await client.initializeSignalIdentity()
                let account = try await verify(
                    code: code,
                    registrationID: Int(registrationID),
                    sessionPublicKey: sessionKey.publicKey,
                )
                guard navigationController?.topViewController === self else {
                    return
                }
                try await completeLogin(
                    account: account,
                    intent: .signIn(.mobileNumber),
                    sessionKey: sessionKey,
                    entropy: nil,
                )
            } catch {
                logger.error(category: "LoginVerificationCode", message: "Login failed: \(error)")
                isBusy = false
                resendButton.isUserInteractionEnabled = true
                switch error {
                case let HTTPClient.HTTPClientError.response(response) where response == .invalidPhoneVerificationCode:
                    verificationCodeField.clear()
                    verificationCodeField.showError()
                    alert(R.string.localizable.the_code_is_incorrect())
                default:
                    alert(error.localizedDescription)
                }
            }
        }
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "login_sms_verify"],
        )
    }
    
}
