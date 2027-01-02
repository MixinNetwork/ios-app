import UIKit
import MixinClient

final class DesktopSessionValidationViewController: UIViewController {
    
    enum Intent {
        case login(id: String, publicKey: String)
        case logout(sessionID: String)
    }
    
    @IBOutlet weak var label: UILabel!
    
    var onSuccess: (() -> Void)?
    
    private let intent: Intent
    
    private let session: SignedInSession
    
    init(session: SignedInSession, intent: Intent) {
        self.session = session
        self.intent = intent
        let nib = R.nib.desktopSessionValidationView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        label.text = switch intent {
        case .login:
            R.string.localizable.desktop_login()
        case .logout:
            R.string.localizable.desktop_logout()
        }
    }
    
}

extension DesktopSessionValidationViewController: AuthenticationIntent {
    
    var intentTitle: String {
        ""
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
        [.allowsBiometricAuthentication, .becomesFirstResponderOnAppear, .neverRequestAddBiometricAuthentication]
    }
    
    func authenticationViewController(
        _ controller: AuthenticationViewController,
        didInput pin: String,
        completion: @escaping @MainActor (AuthenticationViewController.AuthenticationResult) -> Void
    ) {
        let client = session.client
        Task {
            do {
                switch intent {
                case let .login(id, publicKey):
                    let secret = try await client.provisioningSecret(publicKey: publicKey)
                    try await session.tip.encrypt(pin: pin, body: .updateProvisioning(id: id, secret: secret)) { encryptedPIN, _ in
                        try await client.http.provisionDevice(id: id, secret: secret, encryptedPIN: encryptedPIN)
                    }
                case let .logout(sessionID):
                    try await session.tip.encrypt(pin: pin, body: .logoutSession(sessionID: sessionID)) { encryptedPIN, _ in
                        try await client.http.logout(sessionID: sessionID, encryptedPIN: encryptedPIN)
                    }
                }
                completion(.success)
                controller.presentingViewController?.dismiss(animated: true)
                onSuccess?()
            } catch {
                completion(.failure(error: error, retry: .notAllowed))
            }
        }
    }
    
    func authenticationViewControllerWillDismiss(_ controller: AuthenticationViewController) {
        
    }
    
}
