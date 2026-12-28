import UIKit
import MixinClient

class PINValidationViewController: UIViewController {
    
    typealias SuccessCallback = ((String) -> Void) // param is verified PIN
    typealias FailedCallback = (() -> Void)
    
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var pinField: PinField!
    @IBOutlet weak var loadingIndicator: ActivityIndicatorView!
    @IBOutlet weak var descriptionLabel: UILabel!
    @IBOutlet weak var limitationHintView: UIView!
    @IBOutlet weak var numberPadView: NumberPadView!
    
    @IBOutlet weak var numberPadViewBottomConstraint: NSLayoutConstraint!
    
    let presentationManager = PINValidationPresentationManager()
    
    private var onSuccess: SuccessCallback?
    private var onFailed: FailedCallback?
    
    let session: SignedInSession
    
    init(session: SignedInSession) {
        self.session = session
        let nib = R.nib.pinValidationView
        super.init(nibName: nib.name, bundle: nib.bundle)
        transitioningDelegate = presentationManager
        modalPresentationStyle = .custom
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    convenience init(
        session: SignedInSession,
        tips: String?,
        onSuccess: SuccessCallback?,
        onFailed: FailedCallback?,
    ) {
        self.init(session: session)
        if let tips = tips {
            loadViewIfNeeded()
            descriptionLabel.text = tips
        }
        self.onSuccess = onSuccess
        self.onFailed = onFailed
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        numberPadView.target = pinField
    }
    
    @IBAction func pinEditingChangedAction(_ sender: Any) {
        guard pinField.text.count == pinField.numberOfDigits else {
            return
        }
        loadingIndicator.startAnimating()
        pinField.isHidden = true
        pinField.receivesInput = false
        validate(pin: pinField.text)
    }
    
    @IBAction func dismissAction(_ sender: Any) {
        onFailed?()
        dismiss(animated: true, completion: nil)
    }
    
    @IBAction func showLogs(_ sender: Any) {
        let logs = LogViewController(client: session.client, category: .all)
        let navigationController = GeneralAppearanceNavigationController(rootViewController: logs)
        present(navigationController, animated: true)
    }
    
    func validate(pin: String) {
        let client = session.client
        Task {
            do {
                try await session.tip.encrypt(pin: pin, body: .verify) { encryptedPIN, timestamp in
                    try await client.http.verifyPIN(encryptedPIN: encryptedPIN, timestamp: timestamp)
                }
                loadingIndicator.stopAnimating()
                client.userDefaults.wallet.modify(.periodicPINVerificationInterval) { interval in
                    interval = min(PeriodicPINVerificationInterval.max, max(PeriodicPINVerificationInterval.min, interval * 2))
                }
                client.userDefaults.wallet[.lastPINVerifiedDate] = Date()
                self.onSuccess?(pin)
                self.dismiss(animated: true, completion: nil)
            } catch {
                await showFailure(error)
            }
        }
    }
    
    func showFailure(_ error: Error) async {
        pinField.clear()
        pinField.receivesInput = true
        if case HTTPClient.HTTPClientError.response(.tooManyRequests) = error {
            loadingIndicator.stopAnimating()
            limitationHintView.isHidden = false
            descriptionLabel.isHidden = true
            numberPadViewBottomConstraint.constant = numberPadView.frame.height
            UIView.animate(
                withDuration: 0.5,
                delay: 0,
                options: .overdampedCurve,
                animations: view.layoutIfNeeded,
            )
        } else {
            descriptionLabel.text = await PINVerificationFailureHandler.handle(error: error, client: session.client)
            loadingIndicator.stopAnimating()
            pinField.isHidden = false
            descriptionLabel.textColor = .mixinRed
        }
    }
    
}
