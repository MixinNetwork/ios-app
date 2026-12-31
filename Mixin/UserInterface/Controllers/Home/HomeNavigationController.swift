import UIKit
import AVFoundation
import MixinServices

final class HomeNavigationController: GeneralAppearanceNavigationController {
    
    private let interactivePopOutRecognizer = UIScreenEdgePanGestureRecognizer()
    
    private var interactivePopOutTransition: UIPercentDrivenInteractiveTransition?
    
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        .portrait
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        self.interactivePopGestureRecognizer?.isEnabled = true
        self.interactivePopGestureRecognizer?.delegate = self
        interactivePopOutRecognizer.edges = .left
        interactivePopOutRecognizer.addTarget(self, action: #selector(popOutInteractively(_:)))
        interactivePopOutRecognizer.delegate = self
        view.addGestureRecognizer(interactivePopOutRecognizer)
        self.delegate = self
    }
    
    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        viewController.hidesBottomBarWhenPushed = !viewControllers.isEmpty
        super.pushViewController(viewController, animated: animated)
    }
    
    override func setViewControllers(_ viewControllers: [UIViewController], animated: Bool) {
        for (index, viewController) in viewControllers.enumerated() {
            viewController.hidesBottomBarWhenPushed = index > 0
        }
        super.setViewControllers(viewControllers, animated: animated)
    }
    
    func pushQRCodeScannerViewController() {
        if viewControllers.last is QRCodeScannerViewController {
            return
        }
        VideoCaptureDevice.checkAuthorization {
            let scanner = QRCodeScannerViewController()
            self.pushViewController(afterRoot: scanner)
        } onDenied: { alert in
            self.present(alert, animated: true)
        }
    }
    
    func pushMarketViewController(_ viewController: MarketViewController, animated: Bool) {
        if let index = viewControllers.firstIndex(where: { $0 is MarketViewController }) {
            var viewControllers = Array(self.viewControllers[..<index])
            viewControllers.append(viewController)
            setViewControllers(viewControllers, animated: animated)
        } else {
            pushViewController(viewController, animated: animated)
        }
    }
    
    func pushWebViewController(context: MixinWebContext) {
        let web = MixinWebViewController(context: context)
        pushViewController(web, animated: true)
    }
    
    func presentReferralPage() {
        presentAppPage(appID: BotUserID.rewards)
    }
    
    func presentCashPage() {
        presentAppPage(appID: BotUserID.mixinCash)
    }
    
    func presentEarnPage(
        additionalURLQueries: [String: String] = [:]
    ) {
        presentAppPage(
            appID: BotUserID.mixinEarn,
            additionalURLQueries: additionalURLQueries
        )
    }
    
    func presentAppPage(
        appID: String,
        additionalURLQueries: [String: String] = [:]
    ) {
        if let app = AppDAO.shared.getApp(appId: appID) {
            let verified = UserDAO.shared.isVerified(userID: appID)
            let context = MixinWebContext(
                conversationID: "",
                app: app,
                isAppVerified: verified,
                additionalURLQueries: additionalURLQueries,
            )
            pushWebViewController(context: context)
            let updateUser = RefreshUserJob(userIds: [appID])
            ConcurrentJobQueue.shared.addJob(job: updateUser)
            return
        }
        
        let hud = Hud()
        hud.show(style: .busy, text: "")
        UserAPI.showUser(userId: appID) { [weak self] result in
            switch result {
            case .success(let response):
                DispatchQueue.global().async {
                    UserDAO.shared.updateUsers(users: [response])
                }
                hud.hide()
                if let app = response.app {
                    let context = MixinWebContext(
                        conversationID: "",
                        app: app,
                        isAppVerified: response.isVerified,
                        additionalURLQueries: additionalURLQueries,
                    )
                    self?.pushWebViewController(context: context)
                }
            case .failure(let error):
                hud.set(style: .error, text: error.localizedDescription)
                hud.scheduleAutoHidden()
            }
        }
    }
    
    @objc private func popOutInteractively(_ gesture: UIScreenEdgePanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        let decisionDistance = view.bounds.width / 4
        let progress = max(0, min(1, translation.x / decisionDistance))
        switch gesture.state {
        case .began:
            interactivePopOutTransition = UIPercentDrivenInteractiveTransition()
            popViewController(animated: true)
        case .changed:
            interactivePopOutTransition?.update(progress * 0.5)
            if translation.x > decisionDistance {
                gesture.isEnabled = false
                gesture.isEnabled = true
            }
        case .ended, .cancelled:
            let velocity = gesture.velocity(in: view).x
            if velocity >= 0 && (progress > 0.3 || velocity > 300) {
                interactivePopOutTransition?.finish()
            } else {
                interactivePopOutTransition?.cancel()
            }
            interactivePopOutTransition = nil
        default:
            interactivePopOutTransition?.cancel()
            interactivePopOutTransition = nil
        }
    }
    
}

extension HomeNavigationController: UINavigationControllerDelegate {
    
    func navigationController(
        _ navigationController: UINavigationController,
        interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning
    ) -> (any UIViewControllerInteractiveTransitioning)? {
        interactivePopOutTransition
    }
    
    func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        switch operation {
        case .push where toVC is SearchNavigationAnimating:
            SearchPushAnimator()
        case .pop where fromVC is SearchNavigationAnimating:
            SearchPopAnimator()
        case .push where toVC is PopupNavigationAnimating:
            PopInNavigationAnimator()
        case .pop where fromVC is PopupNavigationAnimating:
            PopOutNavigationAnimator()
        default:
            nil
        }
    }
    
}

extension HomeNavigationController: UIGestureRecognizerDelegate {
    
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard !(topViewController is SearchNavigationAnimating) else {
            return false
        }
        switch gestureRecognizer {
        case interactivePopGestureRecognizer:
            guard viewControllers.count > 1, transitionCoordinator == nil else {
                return false
            }
            if let vc = viewControllers.last {
                if let vc = vc as? PopupNavigationAnimating, vc.interactivePopOut {
                    return false
                } else {
                    return !(vc is QRCodeScannerViewController)
                }
            } else {
                return true
            }
        case interactivePopOutRecognizer:
            guard viewControllers.count > 1, transitionCoordinator == nil else {
                return false
            }
            if let vc = viewControllers.last, let vc = vc as? PopupNavigationAnimating {
                return vc.interactivePopOut
            } else {
                return false
            }
        default:
            return true
        }
    }
    
}
