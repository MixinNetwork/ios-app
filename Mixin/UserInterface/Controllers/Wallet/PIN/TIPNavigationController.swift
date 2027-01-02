import UIKit
import MixinClient

final class TIPNavigationController: GeneralAppearanceNavigationController, CheckSessionEnvironmentChild {
    
    private let session: SignedInSession
    
    convenience init(session: SignedInSession, intent: TIP.Action) {
        let intro = TIPIntroViewController(session: session, intent: intent)
        self.init(session: session, intro: intro)
        session.client.logs.tip.info(category: "TIPNavigation", message: "Init with intent: \(intent)")
    }
    
    init(session: SignedInSession, intro: TIPIntroViewController) {
        self.session = session
        super.init(rootViewController: intro)
        session.client.logs.tip.info(category: "TIPNavigation", message: "Init with arbitrary intro")
        modalPresentationStyle = .fullScreen
    }
    
    required init?(coder aDecoder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    func popToFirstFullscreenInput() {
        guard let controller = viewControllers.first(where: { $0 is TIPFullscreenInputViewController }) else {
            session.client.logs.tip.error(category: "TIPNavigation", message: "No fullscreen input in stack")
            return
        }
        session.client.logs.tip.info(category: "TIPNavigation", message: "Popped to fullscreen input")
        popToViewController(controller, animated: true)
    }
    
    func finish(pin: String) {
        session.client.logs.tip.info(category: "TIPNavigation", message: "Finished")
        if isCheckingSessionEnvironment {
            sessionEnvironmentChecker?.check(pin: pin)
        } else {
            presentingViewController?.dismiss(animated: true)
        }
    }
    
}
