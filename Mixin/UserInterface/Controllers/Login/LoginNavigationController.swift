import UIKit
import MixinClient

final class LoginNavigationController: GeneralAppearanceNavigationController {
    
    let client: OnboardingClient
    
    init(client: OnboardingClient) {
        self.client = client
        let onboarding = OnboardingViewController(client: client)
        super.init(rootViewController: onboarding)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        let presentLogRecognizer = UILongPressGestureRecognizer(
            target: self,
            action: #selector(presentLog(_:))
        )
        presentLogRecognizer.minimumPressDuration = 3
        navigationBar.addGestureRecognizer(presentLogRecognizer)
    }
    
    @objc private func presentLog(_ sender: UILongPressGestureRecognizer) {
        switch sender.state {
        case .began:
            var topMost: UIViewController = self
            while let next = topMost.presentedViewController, !next.isBeingDismissed {
                topMost = next
            }
            let log = LoginLogViewController()
            topMost.present(log, animated: true)
        default:
            break
        }
    }
    
}
