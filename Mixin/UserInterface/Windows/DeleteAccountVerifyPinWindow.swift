import UIKit

final class DeleteAccountVerifyPinWindow: UIViewController {
    
    @IBOutlet weak var pinField: PinField!
    @IBOutlet weak var activityIndicatorView: ActivityIndicatorView!
    @IBOutlet weak var pinFieldBottomConstraint: NSLayoutConstraint!
    
    var onSuccess: (() -> Void)?
    
    private let session: SignedInSession
    
    init(session: SignedInSession, onSuccess: @escaping () -> Void) {
        self.session = session
        self.onSuccess = onSuccess
        let nib = R.nib.deleteAccountVerifyPinWindow
        super.init(nibName: nib.name, bundle: nib.bundle)
        transitioningDelegate = BackgroundDismissablePopupPresentationManager.shared
        modalPresentationStyle = .custom
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(keyboardWillChangeFrame(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification,
                                               object: nil)
        pinField.delegate = self
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        pinField.becomeFirstResponder()
    }
    
    @IBAction func closeAction(_ sender: Any) {
        dismiss(animated: true)
    }
    
}

extension DeleteAccountVerifyPinWindow {
    
    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let endFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return
        }
        let screenHeight = view.window?.bounds.height ?? UIScreen.main.bounds.height
        pinFieldBottomConstraint.constant = max(0, screenHeight - endFrame.origin.y) + 120
        view.layoutIfNeeded()
    }
    
}

extension DeleteAccountVerifyPinWindow: PinFieldDelegate {
    
    func inputFinished(pin: String) {
        pinField.isHidden = true
        activityIndicatorView.isHidden = false
        activityIndicatorView.startAnimating()
        let client = session.client
        Task {
            defer {
                activityIndicatorView.stopAnimating()
                activityIndicatorView.isHidden = true
                pinField.isHidden = false
            }
            do {
                try await session.tip.encrypt(pin: pin, body: .verify) { encryptedPIN, timestamp in
                    try await client.http.verifyPIN(encryptedPIN: encryptedPIN, timestamp: timestamp)
                }
                pinField.resignFirstResponder()
                dismiss(animated: true, completion: onSuccess)
            } catch {
                pinField.clear()
                let description = await PINVerificationFailureHandler.handle(error: error, client: client)
                alert(description, cancelHandler: { [weak self] _ in
                    self?.pinField.becomeFirstResponder()
                })
            }
        }
    }
    
}
