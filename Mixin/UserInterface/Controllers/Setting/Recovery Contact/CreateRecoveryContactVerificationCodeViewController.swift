import UIKit
import MixinClient

class CreateRecoveryContactVerificationCodeViewController: VerificationCodeViewController {

    private let session: SignedInSession
    private let pin: String
    private let verificationID: String
    private let identityNumber: String
    
    private let helpButton = UIButton(type: .custom)
    private var helpButtonBottomConstraint: NSLayoutConstraint!
    
    init(
        session: SignedInSession,
        pin: String,
        verificationID: String,
        identityNumber: String,
    ) {
        self.session = session
        self.pin = pin
        self.verificationID = verificationID
        self.identityNumber = identityNumber
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        helpButton.setTitle(R.string.localizable.cant_receive_the_code(), for: .normal)
        helpButton.setTitleColor(R.color.mixin_red(), for: .normal)
        helpButton.titleLabel?.setFont(scaledFor: .systemFont(ofSize: 14), adjustForContentSize: true)
        helpButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        helpButton.addTarget(self, action: #selector(helpAction), for: .touchUpInside)
        helpButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(helpButton)
        helpButton.centerXAnchor.constraint(equalTo: view.centerXAnchor).isActive = true
        helpButton.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor).isActive = true
        helpButtonBottomConstraint = helpButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: 0)
        helpButtonBottomConstraint.isActive = true
        
        resendButton.isHidden = true
        titleLabel.text = R.string.localizable.setting_emergency_send_code(identityNumber)
    }

     @objc func helpAction() {
        UIApplication.shared.open(URL.recoveryContact, options: [:], completionHandler: nil)
    }

    override func layout(for keyboardFrame: CGRect) {
        super.layout(for: keyboardFrame)
        helpButtonBottomConstraint.constant = -keyboardFrame.height - 28
    }

    override func verificationCodeFieldEditingChanged(_ sender: Any) {
        let code = verificationCodeField.text
        let codeCountMeetsRequirement = code.count == verificationCodeField.numberOfDigits
        continueButton.isHidden = !codeCountMeetsRequirement
        if !isBusy && codeCountMeetsRequirement {
            verify()
        }
    }
    
    override func continueAction(_ sender: Any) {
        verify()
    }
    
    private func verify() {
        isBusy = true
        let code = verificationCodeField.text
        let client = session.client
        Task { [weak self, tip = session.tip, pin, verificationID] in
            defer {
                self?.isBusy = false
            }
            do {
                let body = try TIPBody.createEmergencyContact(verificationID: verificationID, code: code)
                let account = try await tip.encrypt(pin: pin, body: body) { encryptedPIN, _ in
                    try await client.http.verifyEmergencyContact(
                        verificationID: verificationID,
                        code: code,
                        encryptedPIN: encryptedPIN,
                    )
                }
                let hadEmergencyContact = await client.account.hasEmergencyContact
                try await client.updateAccount(account)
                self?.showSuccessAlert(hadEmergencyContact: hadEmergencyContact)
                if !hadEmergencyContact {
                    EventReporting.updateRecoveryContact(account.hasEmergencyContact)
                }
            } catch {
                guard !MixinClientError.isLifecycleInterruption(error) else {
                    return
                }
                switch error {
                case HTTPClient.HTTPClientError.response(.tooManyRequests),
                     HTTPClient.HTTPClientError.response(.incorrectPIN):
                    let description = await PINVerificationFailureHandler.handle(error: error, client: client)
                    self?.alert(description)
                case let error as HTTPClient.HTTPClientError:
                    self?.handleVerificationCodeError(error)
                default:
                    self?.alert(error.localizedDescription)
                }
            }
        }
    }
    
    private func showSuccessAlert(hadEmergencyContact: Bool) {
        let title: String
        if hadEmergencyContact {
            title = R.string.localizable.your_emergency_contact_has_been_changed()
        } else {
            title = R.string.localizable.set_emergency_create_successfully()
        }
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: R.string.localizable.ok(), style: .default, handler: { (_) in
            guard let navigationController = self.navigationController else {
                return
            }
            var viewControllers = navigationController.viewControllers
            if let index = viewControllers.firstIndex(where: { $0 is RecoveryKitViewController }) {
                viewControllers.removeLast(viewControllers.count - index - 1)
            }
            viewControllers.append(ViewRecoveryContactViewController(session: self.session))
            navigationController.setViewControllers(viewControllers, animated: true)
        }))
        present(alert, animated: true, completion: nil)
    }
    
}
