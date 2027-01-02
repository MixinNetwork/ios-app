import UIKit
import MixinClient

final class LogoutValidationViewController: UIViewController {
    
    private let session: SignedInSession
    
    @IBOutlet weak var textView: IntroTextView!
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        textView.textAlignment = .center
        textView.font = .preferredFont(forTextStyle: .callout)
        textView.textColor = R.color.text()
        textView.text = R.string.localizable.logout_description()
    }
    
}

extension LogoutValidationViewController: AuthenticationIntent {
    
    var intentTitle: String {
        R.string.localizable.logout_title()
    }
    
    var intentTitleIcon: UIImage? {
        nil
    }
    
    var intentSubtitleIconURL: AuthenticationIntentSubtitleIcon? {
        nil
    }
    
    var intentSubtitle: String {
        ""
    }
    
    var options: AuthenticationIntentOptions {
        [.neverRequestAddBiometricAuthentication, .becomesFirstResponderOnAppear, .viewUnderPINField]
    }
    
    func authenticationViewController(
        _ controller: AuthenticationViewController,
        didInput pin: String,
        completion: @escaping @MainActor (AuthenticationViewController.AuthenticationResult) -> Void
    ) {
        Task { @MainActor in
            let client = session.client
            do {
                let encryptedPIN = try await session.tip.encryptTIPPIN(
                    pin: pin,
                    body: TIPBody.logoutSession(sessionID: client.sessionID),
                )
                try await client.http.logout(sessionID: client.sessionID, encryptedPIN: encryptedPIN)
            } catch {
                completion(.failure(error: error, retry: .inputPINAgain))
                return
            }
            // The session is already revoked, don't ask for the PIN again if this fails. If the client is
            // still signed in, the next request signs it out.
            try? await client.signOut(reason: .userInitiated)
            completion(.success)
            controller.presentingViewController?.dismiss(animated: true)
        }
    }
    
    func authenticationViewControllerWillDismiss(_ controller: AuthenticationViewController) {
        
    }
    
}
