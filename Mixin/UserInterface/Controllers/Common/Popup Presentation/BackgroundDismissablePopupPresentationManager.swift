import UIKit

final class BackgroundDismissablePopupPresentationManager: NSObject, UIViewControllerTransitioningDelegate {
    
    static let shared = BackgroundDismissablePopupPresentationManager(dimmingAlpha: 0.3)
    
    private let dimmingAlpha: CGFloat
    
    init(dimmingAlpha: CGFloat) {
        self.dimmingAlpha = dimmingAlpha
    }
    
    func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        PopupPresentationAnimator(isPresenting: true)
    }
    
    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        PopupPresentationAnimator(isPresenting: false)
    }
    
    func presentationController(forPresented presented: UIViewController, presenting: UIViewController?, source: UIViewController) -> UIPresentationController? {
        let controller = BackgroundDismissablePopupPresentationController(presentedViewController: presented, presenting: presenting)
        controller.dimmingAlpha = dimmingAlpha
        return controller
    }
    
}
