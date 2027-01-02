import UIKit
import MixinClient

final class ConsolidateOutputsViewController: UIViewController {
    
    enum Result {
        case success
        case userCancelled
    }
    
    @IBOutlet weak var contentStackView: UIStackView!
    @IBOutlet weak var iconImageView: UIImageView!
    
    let session: SignedInSession
    
    var onCompletion: ((Result) -> Void)?
    
    private let token: MixinTokenItem
    private let traceID = UUID().uuidString.lowercased()
    
    init(session: SignedInSession, token: MixinTokenItem) {
        self.session = session
        self.token = token
        let nib = R.nib.consolidateOutputsView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
}

extension ConsolidateOutputsViewController: AuthenticationIntent {
    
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
        [.allowsBiometricAuthentication, .becomesFirstResponderOnAppear]
    }
    
    func authenticationViewController(
        _ controller: AuthenticationViewController,
        didInput pin: String,
        completion: @escaping @MainActor (AuthenticationViewController.AuthenticationResult) -> Void
    ) {
        Task {
            do {
                let account = await session.client.account
                let me = UserItem.createUser(
                    userId: account.userID,
                    fullName: account.fullName,
                    identityNumber: account.identityNumber,
                    avatarUrl: account.avatarURL,
                    appId: nil,
                    membership: account.userMembership,
                )
                guard let outputs = try await session.utxoService.collectConsolidationOutputs(kernelAssetID: token.kernelAssetID) else {
                    throw HTTPClient.HTTPClientError.response(.insufficientPool)
                }
                let operation = TransferPaymentOperation.consolidation(
                    session: session,
                    traceID: traceID,
                    outputs: outputs,
                    destination: .user(me),
                    token: token
                )
                try await operation.start(pin: pin)
                completion(.success)
                controller.presentingViewController?.dismiss(animated: true, completion: { [onCompletion] in
                    onCompletion?(.success)
                })
            } catch {
                session.client.logs.general.error(category: "Consolidation", message: "Failed to consolidate: \(error)")
                let action: AuthenticationViewController.RetryAction
                switch error {
                case HTTPClient.HTTPClientError.response(.malformedPin), HTTPClient.HTTPClientError.response(.incorrectPIN), HTTPClient.HTTPClientError.response(.insufficientPool), HTTPClient.HTTPClientError.response(.internalServerError):
                    action = .inputPINAgain
                case HTTPClient.HTTPClientError.response(.notRegisteredToSafe):
                    action = .notAllowed
                default:
                    action = .notAllowed
                }
                completion(.failure(error: error, retry: action))
            }
        }
    }
    
    func authenticationViewControllerWillDismiss(_ controller: AuthenticationViewController) {
        onCompletion?(.userCancelled)
    }
    
}
