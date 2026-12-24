import UIKit
import MixinClient

class FullscreenPINInputViewController: KeyboardBasedLayoutViewController {
    
    @IBOutlet weak var contentStackView: UIStackView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var pinField: PinField!
    @IBOutlet weak var continueButton: StyledButton!
    
    @IBOutlet weak var continueButtonBottomConstraint: NSLayoutConstraint!
    
    var isBusy = false {
        didSet {
            continueButton.isBusy = isBusy
            pinField.receivesInput = !isBusy
        }
    }
    
    init() {
        let nib = R.nib.fullscreenPINValidationView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        pinField.becomeFirstResponder()
        continueButton.style = .filled
        continueButton.setTitle(R.string.localizable.continue(), for: .normal)
        continueButton.titleLabel?.setFont(scaledFor: .systemFont(ofSize: 16, weight: .medium), adjustForContentSize: true)
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !pinField.isFirstResponder {
            pinField.becomeFirstResponder()
        }
    }
    
    override func layout(for keyboardFrame: CGRect) {
        continueButtonBottomConstraint.constant = keyboardFrame.height + 20
        view.layoutIfNeeded()
    }
    
    @IBAction func pinFieldChangedAction(_ sender: Any) {
        let canContinue = pinField.text.count == pinField.numberOfDigits
        continueButton.isEnabled = canContinue
        if canContinue {
            continueAction(sender)
        }
    }
    
    @IBAction func continueAction(_ sender: Any) {
        
    }
    
}

class FullscreenPINValidationViewController: FullscreenPINInputViewController {
    
    let session: SignedInSession
    
    init(session: SignedInSession) {
        self.session = session
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func continueAction(_ sender: Any) {
        guard !isBusy else {
            return
        }
        isBusy = true
        let pin = pinField.text
        Task { [weak self, session] in
            do {
                try await session.tip.encrypt(pin: pin, body: .verify) { encryptedPIN, timestamp in
                    try await session.client.http.verifyPIN(encryptedPIN: encryptedPIN, timestamp: timestamp)
                }
                self?.isBusy = false
                self?.pinIsVerified(pin: pin)
            } catch {
                let description = await PINVerificationFailureHandler.handle(error: error, client: session.client)
                self?.isBusy = false
                self?.pinField.clear()
                self?.alert(description)
            }
        }
    }
    
    func pinIsVerified(pin: String) {
        
    }
    
}
