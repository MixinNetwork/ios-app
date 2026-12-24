import UIKit
import MixinClient

final class TIPFullscreenInputViewController: UIViewController {
    
    enum Action: CustomDebugStringConvertible {
        
        case create(InitializeStep)
        case change(_ fromLegacy: Bool, _ step: ChangeStep)
        
        var debugDescription: String {
            switch self {
            case .create(let step):
                return "create(\(step.debugDescription))"
            case let .change(fromLegacy, step):
                return "change(\(fromLegacy), \(step))"
            }
        }
        
    }
    
    enum InitializeStep: CustomDebugStringConvertible {
        
        case input
        case confirmation(step: UInt, previous: String)
        
        var debugDescription: String {
            switch self {
            case .input:
                return "input"
            case let .confirmation(step, _):
                return "confirmation step \(step)"
            }
        }
        
    }
    
    enum ChangeStep: CustomDebugStringConvertible {
        
        case verify
        case input(old: String)
        case confirmation(step: UInt, old: String, new: String)
        
        var debugDescription: String {
            switch self {
            case .verify:
                return "verify"
            case .input:
                return "input"
            case let .confirmation(step, _, _):
                return "confirmation step \(step)"
            }
        }
        
    }
    
    @IBOutlet weak var pinField: PinField!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var subtitleLabel: UILabel!
    @IBOutlet weak var continueButton: ConfigurationBasedBusyButton!
    
    private let session: SignedInSession
    private let logger: MixinLogger
    private let action: Action
    private let confirmationStepCount = 2
    
    private var isBusy = false {
        didSet {
            continueButton.isBusy = isBusy
            continueButton.isEnabled = isBusy
            pinField.receivesInput = !isBusy
        }
    }
    
    private var tipNavigationController: TIPNavigationController? {
        navigationController as? TIPNavigationController
    }
    
    init(session: SignedInSession, action: Action) {
        self.session = session
        logger = session.client.logs.tip
        self.action = action
        let nib = R.nib.tipFullscreenInputView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = .customerService(
            target: self,
            action: #selector(presentCustomerService(_:))
        )
        let title: String
        switch action {
        case .create(.input):
            EventReporting.report(event: .signUpPINSet)
            title = R.string.localizable.tip_create_pin_title()
            subtitleLabel.text = ""
        case .change(_, .verify):
            title = R.string.localizable.enter_your_old_pin()
            subtitleLabel.text = ""
        case .change(_, .input):
            title = R.string.localizable.set_new_pin()
            subtitleLabel.text = ""
        case let .create(.confirmation(step, _)), let .change(_, .confirmation(step, _, _)):
            switch step {
            case 0:
                title = R.string.localizable.pin_confirm_hint()
                subtitleLabel.text = R.string.localizable.pin_lost_hint()
            default:
                title = R.string.localizable.pin_confirm_again_hint()
                subtitleLabel.text = R.string.localizable.third_pin_confirm_hint()
            }
        }
        titleLabel.attributedText = {
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineHeightMultiple = 1.5
            paragraphStyle.alignment = .center
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 18, weight: .semibold),
                .foregroundColor: R.color.text()!,
                .paragraphStyle: paragraphStyle,
            ]
            return NSAttributedString(string: title, attributes: attributes)
        }()
        continueButton.configuration?.attributedTitle = {
            var attributes = AttributeContainer()
            attributes.font = UIFontMetrics.default.scaledFont(
                for: .systemFont(ofSize: 16, weight: .medium)
            )
            return AttributedString(
                R.string.localizable.continue(),
                attributes: attributes
            )
        }()
        continueButton.snp.makeConstraints { make in
            make.bottom.equalTo(view.keyboardLayoutGuide.snp.top)
                .offset(-26)
        }
        pinField.becomeFirstResponder()
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !pinField.isFirstResponder {
            pinField.becomeFirstResponder()
        }
        pinField.clear()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        logger.info(category: "TIPFullscreenInput", message: "View did appear with action: \(action.debugDescription)")
    }
    
    @IBAction func pinFieldEditingChanged(_ field: PinField) {
        guard !isBusy, pinField.text.count == pinField.numberOfDigits else {
            return
        }
        let pin = pinField.text
        
        switch action {
        case .create(.input), .change(_, .input):
            if pin == "123456" || Set(pin).count < 3 {
                pinField.clear()
                alert(R.string.localizable.wallet_password_unsafe())
                return
            }
        default:
            break
        }
        
        switch action {
        case .create(.input):
            let next = TIPFullscreenInputViewController(
                session: session,
                action: .create(.confirmation(step: 0, previous: pin)),
            )
            navigationController?.pushViewController(next, animated: true)
        case let .create(.confirmation(step, previous)):
            guard pin == previous else {
                alert(R.string.localizable.wallet_password_not_equal()) { _ in
                    self.navigationController?.popViewController(animated: true)
                }
                return
            }
            if step == confirmationStepCount - 1 {
                let quiz = TIPQuizViewController(session: session, pin: pin)
                navigationController?.pushViewController(replacingCurrent: quiz, animated: true)
            } else {
                let next = TIPFullscreenInputViewController(
                    session: session,
                    action: .create(.confirmation(step: step + 1, previous: pin))
                )
                navigationController?.pushViewController(replacingCurrent: next, animated: true)
            }
        case let .change(fromLegacy, .verify):
            isBusy = true
            Task { [session] in
                defer { isBusy = false }
                do {
                    try await session.tip.verifyPIN(pin)
                    self.logger.info(category: "TIPFullscreenInput", message: "PIN verified")
                    session.client.userDefaults.wallet[.lastPINVerifiedDate] = Date()
                    let next = TIPFullscreenInputViewController(
                        session: self.session,
                        action: .change(fromLegacy, .input(old: pin)),
                    )
                    self.navigationController?.pushViewController(next, animated: true)
                } catch {
                    self.logger.error(category: "TIPFullscreenInput", message: "PIN verification failed: \(error)")
                    self.pinField.clear()
                    let description = await PINVerificationFailureHandler.handle(error: error, client: session.client)
                    alert(description)
                }
            }
        case let .change(fromLegacy, .input(old)):
            let next = TIPFullscreenInputViewController(
                session: session,
                action: .change(fromLegacy, .confirmation(step: 0, old: old, new: pin)),
            )
            navigationController?.pushViewController(next, animated: true)
        case let .change(fromLegacy, .confirmation(step, old, new)):
            guard pin == new else {
                alert(R.string.localizable.wallet_password_not_equal(), cancelHandler: { _ in
                    self.tipNavigationController?.popToFirstFullscreenInput()
                })
                return
            }
            if step == confirmationStepCount - 1 {
                let action: TIPActionViewController.Action
                if fromLegacy {
                    action = .change(old: .legacy(old), new: new)
                } else {
                    action = .change(old: .tip(old), new: new)
                }
                let viewController = TIPActionViewController(session: session, action: action)
                navigationController?.setViewControllers([viewController], animated: true)
            } else {
                let next = TIPFullscreenInputViewController(
                    session: session,
                    action: .change(fromLegacy, .confirmation(step: step + 1, old: old, new: new)),
                )
                navigationController?.pushViewController(next, animated: true)
            }
        }
    }
    
    @objc private func applicationDidBecomeActive() {
        if !pinField.isFirstResponder {
            pinField.becomeFirstResponder()
        }
    }
    
    @objc func presentCustomerService(_ sender: Any) {
        CustomerServiceViewController.invoke(
            session: session,
            presentLoginLogsOnLongPressingTitle: true,
            reportingTags: ["source": "tip_\(action.debugDescription)"],
        )
    }
    
}
