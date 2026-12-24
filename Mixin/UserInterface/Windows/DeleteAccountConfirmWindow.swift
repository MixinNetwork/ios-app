import UIKit
import MixinFoundation
import MixinClient

final class DeleteAccountConfirmWindow: UIViewController {
    
    @IBOutlet weak var pinField: PinField!
    @IBOutlet weak var textLabel: TextLabel!
    
    @IBOutlet weak var textLabelHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var textLabelBottomConstraint: NSLayoutConstraint!
    @IBOutlet weak var textLabelLeadingConstraint: NSLayoutConstraint!
    @IBOutlet weak var textLabelTrailingConstraint: NSLayoutConstraint!
    
    private var lastViewWidth: CGFloat = 0
    private let verificationID: String?
    
    private let session: SignedInSession
    
    init(session: SignedInSession, verificationID: String?) {
        self.session = session
        self.verificationID = verificationID
        let nib = R.nib.deleteAccountConfirmWindow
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
        
        textLabel.font = .preferredFont(forTextStyle: .callout)
        textLabel.lineSpacing = 4
        textLabel.textColor = R.color.text()!
        textLabel.detectLinks = false
        
        let thirtyDaysLater = Date().addingTimeInterval(30 * .day)
        let date = DateFormatter.deleteAccount.string(from: thirtyDaysLater)
        let hint = R.string.localizable.setting_delete_account_pin_content(date)
        let learnMoreRange = (hint as NSString).range(
            of: R.string.localizable.learn_more(),
            options: [.backwards, .caseInsensitive]
        )
        if learnMoreRange.location != NSNotFound && learnMoreRange.length != 0 {
            textLabel.setText(hint, additionalLinks: [learnMoreRange: URL.deleteAccount])
        } else {
            textLabel.text = hint
        }
        textLabel.delegate = self
        pinField.becomeFirstResponder()
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard view.bounds.width != lastViewWidth else {
            return
        }
        let labelWidth = view.bounds.width
            - textLabelLeadingConstraint.constant
            - textLabelTrailingConstraint.constant
        let sizeToFitLabel = CGSize(width: labelWidth, height: UIView.layoutFittingExpandedSize.height)
        textLabelHeightConstraint.constant = textLabel.sizeThatFits(sizeToFitLabel).height
        lastViewWidth = view.bounds.width
    }
    
    @IBAction func closeAction(_ sender: Any) {
        dismiss(animated: true)
    }
    
}

extension DeleteAccountConfirmWindow {
    
    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let endFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return
        }
        let screenHeight = view.window?.bounds.height ?? UIScreen.main.bounds.height
        textLabelBottomConstraint.constant = max(0, screenHeight - endFrame.origin.y) + 60
        view.layoutIfNeeded()
    }
    
}

extension DeleteAccountConfirmWindow: PinFieldDelegate {
    
    func inputFinished(pin: String) {
        let hud = Hud()
        hud.show(style: .busy, text: "")
        let client = session.client
        Task {
            defer { hud.hide() }
            do {
                let body = if let verificationID {
                    try TIPBody.deactivateUser(verificationID: verificationID)
                } else {
                    try TIPBody.deactivateUser(userID: client.userID)
                }
                try await session.tip.encrypt(pin: pin, body: body) { [verificationID] encryptedPIN, _ in
                    try await client.http.deactivateAccount(verificationID: verificationID, encryptedPIN: encryptedPIN)
                }
            } catch {
                pinField.clear()
                let description = await PINVerificationFailureHandler.handle(error: error, client: client)
                alert(description, cancelHandler: { [weak self] _ in
                    self?.pinField.becomeFirstResponder()
                })
                return
            }
            do {
                try await client.signOut(reason: .userInitiated)
            } catch {
                // The account is already deactivated, don't ask for the PIN again. If the client is still
                // signed in, the next request signs it out because the session is revoked.
                dismiss(animated: true)
            }
        }
    }
    
}

extension DeleteAccountConfirmWindow: CoreTextLabelDelegate {
    
    func coreTextLabel(_ label: CoreTextLabel, didSelectURL url: URL) {
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }
    
    func coreTextLabel(_ label: CoreTextLabel, didLongPressOnURL url: URL) {
        
    }
    
}
