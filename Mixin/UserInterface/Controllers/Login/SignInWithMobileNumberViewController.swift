import UIKit
import MixinReporting
import CoreTelephony
import MixinClient

final class SignInWithMobileNumberViewController: MobileNumberViewController {
    
    private let cellularData = CTCellularData()
    private let client: OnboardingClient
    private let loginSource: String
    
    private weak var signUpButton: UIButton!
    private weak var actionStackViewToKeyboardConstraint: NSLayoutConstraint!
    private weak var actionStackViewToSignUpConstraint: NSLayoutConstraint!
    
    private lazy var captcha = Captcha(viewController: self, logger: client.logs.login)
    
    private var isViewAppearing = false
    private var isBusy = false
    
    init(client: OnboardingClient, loginSource: String) {
        self.client = client
        self.loginSource = loginSource
        super.init(style: .secondary)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItems = [
            .customerService(target: self, action: #selector(presentCustomerService(_:))),
        ]
        
        declarationTextView.textContainerInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        declarationTextView.textColor = R.color.text_tertiary()
        declarationTextView.textAlignment = .center
        declarationTextView.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 14))
        declarationTextView.adjustsFontForContentSizeCategory = true
        declarationTextView.text = R.string.localizable.mobile_number_description()
        
        let signUpConfig: UIButton.Configuration = {
            var config: UIButton.Configuration = .filled()
            config.baseBackgroundColor = R.color.background()
            config.baseForegroundColor = R.color.theme()
            config.attributedTitle = AttributedString(
                string: R.string.localizable.sign_in_no_account(),
                scalingByFontSize: 16,
                weight: .medium
            )
            config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20)
            config.cornerStyle = .capsule
            return config
        }()
        let signUpButton = UIButton(configuration: signUpConfig)
        if let label = signUpButton.titleLabel {
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.5
        }
        contentView.addSubview(signUpButton)
        signUpButton.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(36)
            make.trailing.equalToSuperview().offset(-36)
            make.bottom.equalTo(contentView.snp.bottom).offset(-30)
            make.top.greaterThanOrEqualTo(actionStackView.snp.bottom).offset(10)
        }
        signUpButton.addTarget(self, action: #selector(signup(_:)), for: .touchUpInside)
        self.signUpButton = signUpButton
        
        let actionStackViewToKeyboardConstraint = actionStackView.bottomAnchor
            .constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -26)
        actionStackViewToKeyboardConstraint.priority = .almostInexist
        self.actionStackViewToKeyboardConstraint = actionStackViewToKeyboardConstraint
        
        let actionStackViewToSignUpConstraint = actionStackView.bottomAnchor
            .constraint(equalTo: signUpButton.topAnchor, constant: -16)
        actionStackViewToSignUpConstraint.priority = .almostRequired
        self.actionStackViewToSignUpConstraint = actionStackViewToSignUpConstraint
        
        NSLayoutConstraint.activate([
            actionStackViewToKeyboardConstraint,
            actionStackViewToSignUpConstraint,
        ])
        
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        
        textField.becomeFirstResponder()
        EventReporting.report(
            event: .loginStart,
            tags: [
                "type": "phone_number",
                "source": loginSource,
            ]
        )
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isViewAppearing = true
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isViewAppearing = false
    }
    
    override func continueToNext(_ sender: Any) {
        let message = R.string.localizable.text_confirm_send_code(fullNumber(withSpacing: true))
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: R.string.localizable.change(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.confirm(), style: .default, handler: { _ in
            self.requestVerificationCode(captchaToken: nil)
            EventReporting.report(event: .loginSMSSendConfirmed)
        }))
        present(alert, animated: true, completion: nil)
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "sign_in_phone_number"],
        )
    }
    
    @objc private func signup(_ sender: Any) {
        let intro = CreateAccountIntroductionViewController(client: client, signUpSource: "login_phone_number")
        present(intro, animated: true)
    }
    
    @objc private func keyboardWillShow(_ notification: Notification) {
        signUpButton.alpha = 0
        actionStackViewToKeyboardConstraint.priority = .almostRequired
        actionStackViewToSignUpConstraint.priority = .almostInexist
        if isViewAppearing {
            view.layoutIfNeeded()
        }
    }
    
    @objc private func keyboardWillHide(_ notification: Notification) {
        if !isBusy && presentedViewController == nil {
            signUpButton.alpha = 1
        }
        actionStackViewToKeyboardConstraint.priority = .almostInexist
        actionStackViewToSignUpConstraint.priority = .almostRequired
        if isViewAppearing {
            view.layoutIfNeeded()
        }
    }
    
}

extension SignInWithMobileNumberViewController: Captcha.Reporting {
    
    var reportingContent: (event: EventReporting.Event, type: String?) {
        (event: .loginCAPTCHA, type: "phone_number")
    }
    
}

extension SignInWithMobileNumberViewController {
    
    private func updateViews(isBusy: Bool) {
        self.isBusy = isBusy
        continueButton.isBusy = isBusy
        signUpButton.alpha = isBusy ? 0 : 1
    }
    
    private func requestVerificationCode(captchaToken token: CaptchaToken?) {
        updateViews(isBusy: true)
        client.logs.login.info(category: "SignUpWithMobileNumber", message: "Request code")
        let phoneNumber = fullNumber(withSpacing: false)
        let displayPhoneNumber = fullNumber(withSpacing: true)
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
                let context = MobileNumberLoginContext(
                    client: client,
                    phoneNumber: phoneNumber,
                    displayPhoneNumber: displayPhoneNumber,
                    deactivation: Deactivation(
                        requestedAt: verification.deactivationRequestedAt,
                        effectiveAt: verification.deactivationEffectiveAt,
                    ),
                    verificationID: verification.id,
                    hasEmergencyContact: verification.hasEmergencyContact,
                )
                let verify = PhoneNumberLoginVerificationCodeViewController(context: context)
                navigationController?.pushViewController(verify, animated: true)
                updateViews(isBusy: false)
            } catch let HTTPClient.HTTPClientError.response(error) where error == .requiresCaptcha {
                self?.captcha.validate(errorDescription: error.description) { [weak self] result in
                    switch result {
                    case .success(let token):
                        self?.requestVerificationCode(captchaToken: token)
                    case .cancel, .timedOut:
                        self?.updateViews(isBusy: false)
                    }
                }
            } catch {
                client.logs.login.error(category: "SignUpWithMobileNumber", message: "Failed: \(error)")
                guard let self else {
                    return
                }
                updateViews(isBusy: false)
                guard !MixinClientError.isLifecycleInterruption(error) else {
                    return
                }
                var tags = ["type": "phone"]
                switch error {
                case HTTPClient.HTTPClientError.transportFailed(NSURLErrorNotConnectedToInternet, _) where cellularData.restrictedState == .restricted:
                    alertSettings(R.string.localizable.permission_denied_network_hint())
                    return
                case let HTTPClient.HTTPClientError.response(response):
                    tags["error_code"] = String(response.code)
                    tags["error_type"] = response.status >= 500 ? "server_error" : "client_error"
                default:
                    ErrorReporting.report(error: error)
                }
                EventReporting.report(event: .errorSessionVerifications, tags: tags)
                alert(error.localizedDescription)
            }
        }
    }
    
}
