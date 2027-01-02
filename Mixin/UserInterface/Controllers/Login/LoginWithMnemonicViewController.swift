import UIKit
import CryptoKit
import MixinClient

final class LoginWithMnemonicViewController: IntroductionViewController, LoginAccountHandler {
    
    enum Action {
        case signInWithMixinMnemonics(MixinMnemonics)
        case signInWithBIP39Mnemonics(MixinMnemonics)
        case signUp
    }
    
    let client: OnboardingClient
    private let action: Action
    private let busyIndicator = ActivityIndicatorView()
    
    private lazy var captcha = Captcha(viewController: self, logger: client.logs.login)
    
    private weak var loginButtonIfLoaded: UIButton?
    
    private var loginContext: LoginContext?
    private var loginTask: Task<Void, Never>?
    
    init(client: OnboardingClient, action: Action) {
        self.client = client
        self.action = action
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        imageViewTopConstraint.constant = switch ScreenHeight.current {
        case .short:
            40
        case .medium:
            80
        case .long, .extraLong:
            120
        }
        contentLabelTopConstraint.constant = 16
        imageView.image = R.image.mnemonic_login()
        contentTextView.font = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: 14))
        contentTextView.adjustsFontForContentSizeCategory = true
        contentTextView.textAlignment = .center
        actionStackView.spacing = 10
        actionButton.addTarget(self, action: #selector(login(_:)), for: .touchUpInside)
        actionButton.setTitle(R.string.localizable.retry(), for: .normal)
        actionButton.titleLabel?.setFont(scaledFor: .systemFont(ofSize: 16, weight: .medium), adjustForContentSize: true)
        switch action {
        case .signInWithMixinMnemonics, .signInWithBIP39Mnemonics:
            break
        case .signUp:
            var config: UIButton.Configuration = .plain()
            config.titleAlignment = .center
            var attributes = AttributeContainer()
            attributes.font = UIFontMetrics.default.scaledFont(
                for: .systemFont(ofSize: 16, weight: .medium)
            )
            attributes.foregroundColor = R.color.theme()
            config.attributedTitle = AttributedString(
                R.string.localizable.sign_up_have_account(),
                attributes: attributes
            )
            config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 0, bottom: 11, trailing: 0)
            let loginButton = UIButton(configuration: config)
            actionStackView.addArrangedSubview(loginButton)
            loginButton.addTarget(self, action: #selector(goToSignIn(_:)), for: .touchUpInside)
            loginButtonIfLoaded = loginButton
        }
        busyIndicator.tintColor = R.color.outline_primary()
        actionStackView.addArrangedSubview(busyIndicator)
        busyIndicator.snp.makeConstraints { make in
            make.height.equalTo(48)
        }
        
        login(self)
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController == nil {
            loginTask?.cancel()
        }
    }
    
    @objc private func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "login_mnemonic_phrase"],
        )
    }
    
    @objc private func login(_ sender: Any) {
        showLoading()
        verifySession(captchaToken: nil)
    }
    
    @objc private func goToSignIn(_ sender: Any) {
        let signIn = SignInWithMobileNumberViewController(client: client, loginSource: "sign_up")
        navigationController?.pushViewController(replacingCurrent: signIn, animated: true)
    }
    
    private func showLoading() {
        navigationItem.rightBarButtonItem = nil
        titleLabel.text = switch action {
        case .signInWithMixinMnemonics, .signInWithBIP39Mnemonics:
            R.string.localizable.signing_in_to_your_account()
        case .signUp:
            R.string.localizable.creating_your_account()
        }
        busyIndicator.startAnimating()
        actionButton.isHidden = true
        loginButtonIfLoaded?.isHidden = true
        contentTextView.textColor = R.color.text_tertiary()
        contentTextView.text = R.string.localizable.mnemonic_phrase_take_long()
        contentTextView.isHidden = false
    }
    
    private func showError(_ description: String) {
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:))
        )
        switch action {
        case .signInWithMixinMnemonics, .signInWithBIP39Mnemonics:
            titleLabel.text = R.string.localizable.signing_in_to_your_account()
        case .signUp:
            titleLabel.text = R.string.localizable.account_creation_failed()
        }
        busyIndicator.stopAnimating()
        actionButton.isHidden = false
        loginButtonIfLoaded?.isHidden = false
        contentTextView.textColor = R.color.error_red()
        contentTextView.text = description
        contentTextView.isHidden = false
    }
    
}

extension LoginWithMnemonicViewController: Captcha.Reporting {
    
    var reportingContent: (event: EventReporting.Event, type: String?) {
        switch action {
        case .signUp:
            (event: .signUpCAPTCHA, type: nil)
        case .signInWithMixinMnemonics, .signInWithBIP39Mnemonics:
            (event: .loginCAPTCHA, type: "mnemonic_phrase")
        }
    }
    
}

extension LoginWithMnemonicViewController {
    
    private struct LoginContext {
        let verification: SessionVerificationContext
        let verificationID: String
        let sessionKey: Ed25519PrivateKey
    }
    
    private func verifySession(captchaToken: CaptchaToken?) {
        let logger = client.logs.login
        loginTask = Task { [self] in
            do {
                if let loginContext {
                    logger.info(category: "MnemonicLogin", message: "Using saved context")
                    try await login(context: loginContext)
                    return
                }
                let mnemonics: MixinMnemonics
                switch action {
                case let .signInWithMixinMnemonics(value):
                    logger.info(category: "MnemonicLogin", message: "Sign in with arbitrary mixin mnemonics")
                    mnemonics = value
                case let .signInWithBIP39Mnemonics(value):
                    logger.info(category: "MnemonicLogin", message: "Sign in with arbitrary bip39 mnemonics")
                    mnemonics = value
                case .signUp:
                    if let entropy = try await client.mnemonicsEntropy() {
                        logger.info(category: "MnemonicLogin", message: "Sign up with saved mnemonics")
                        mnemonics = try MixinMnemonics(entropy: entropy)
                    } else {
                        logger.info(category: "MnemonicLogin", message: "Sign up with random mnemonics")
                        mnemonics = try .random()
                        try await client.setMnemonicsEntropy(mnemonics.entropy)
                        logger.info(category: "MnemonicLogin", message: "Mnemonics saved to Keychain")
                    }
                }
                let verification = try await SessionVerificationContext.generate(mnemonics: mnemonics)
                let parameters = captchaToken?.asVerificationParameters()
                logger.info(category: "MnemonicLogin", message: "Verify session")
                let response = try await client.http.verifications(
                    publicKey: verification.publicKey,
                    message: verification.message,
                    signature: verification.signature,
                    captchaParameters: parameters,
                )
                try Task.checkCancellation()
                let context = LoginContext(
                    verification: verification,
                    verificationID: response.id,
                    sessionKey: try Ed25519PrivateKey(),
                )
                if let deactivation = Deactivation(
                    requestedAt: response.deactivationRequestedAt,
                    effectiveAt: response.deactivationEffectiveAt,
                ) {
                    let window = DeleteAccountAbortWindow(deactivation: deactivation) { [weak self] abort in
                        if abort {
                            self?.navigationController?.popToRootViewController(animated: true)
                        } else {
                            self?.loginContext = context
                            self?.verifySession(captchaToken: nil)
                        }
                    }
                    present(window, animated: true)
                } else {
                    loginContext = context
                    try await login(context: context)
                }
            } catch let HTTPClient.HTTPClientError.response(error) where error == .requiresCaptcha {
                loginContext = nil
                logger.info(category: "MnemonicLogin", message: "Captcha")
                captcha.validate(errorDescription: error.description) { [weak self] result in
                    switch result {
                    case .success(let token):
                        self?.verifySession(captchaToken: token)
                    case .cancel, .timedOut:
                        self?.navigationController?.popViewController(animated: true)
                    }
                }
            } catch {
                guard !Task.isCancelled else {
                    return
                }
                logger.error(category: "MnemonicLogin", message: "\(error)")
                if loginContext == nil {
                    let source = switch action {
                    case .signInWithMixinMnemonics, .signInWithBIP39Mnemonics: "login"
                    case .signUp: "sign_up"
                    }
                    EventReporting.report(event: .errorSessionVerifications, tags: ["source": source])
                }
                showError(error.localizedDescription)
            }
        }
    }
    
    private func login(context: LoginContext) async throws {
        client.logs.login.info(category: "MnemonicLogin", message: "Login")
        let signature = try context.verification.masterKey.signature(for: Data(context.verificationID.utf8))
        let registrationID = try await client.initializeSignalIdentity()
        let account = try await client.http.verifications(
            verificationID: context.verificationID,
            masterSignature: signature,
            registrationID: Int(registrationID),
            sessionPublicKey: context.sessionKey.publicKey,
        )
        let intent: AccountVerificationIntent
        switch action {
        case .signInWithMixinMnemonics:
            intent = .signIn(.mixinMnemonics)
        case .signInWithBIP39Mnemonics:
            intent = .signIn(.bip39Mnemonics)
        case .signUp:
            intent = .signUp(.mixinMnemonics)
            EventReporting.report(event: .signUpAccountCreated)
        }
        try await completeLogin(
            account: account,
            intent: intent,
            sessionKey: context.sessionKey,
            entropy: context.verification.mnemonics.entropy,
        )
    }
    
}
