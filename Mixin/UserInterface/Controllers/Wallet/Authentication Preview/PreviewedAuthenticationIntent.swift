import UIKit

final class PreviewedAuthenticationIntent: @MainActor AuthenticationIntent {
    
    let intentTitle: String = R.string.localizable.continue_with_pin()
    let intentTitleIcon: UIImage? = R.image.ic_pin_setting()
    let intentSubtitleIconURL: AuthenticationIntentSubtitleIcon? = nil
    let intentSubtitle = ""
    let options: AuthenticationIntentOptions = [
        .allowsBiometricAuthentication,
        .becomesFirstResponderOnAppear,
        .neverRequestAddBiometricAuthentication,
    ]
    let authenticationViewController: AuthenticationViewController? = nil
    
    private let onInput: (String) -> Void
    
    init(onInput: @escaping (String) -> Void) {
        self.onInput = onInput
    }
    
    @MainActor
    func authenticationViewController(
        _ controller: AuthenticationViewController,
        didInput pin: String,
        completion: @escaping @MainActor (AuthenticationViewController.AuthenticationResult) -> Void
    ) {
        completion(.success)
        onInput(pin)
        controller.presentingViewController?.dismiss(animated: true)
    }
    
    func authenticationViewControllerWillDismiss(_ controller: AuthenticationViewController) {
        
    }
    
}
