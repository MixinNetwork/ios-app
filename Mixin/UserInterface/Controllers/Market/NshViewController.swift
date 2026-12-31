import UIKit
import SafariServices
import MixinServices
import NativeShell

final class NshViewController: UIViewController {

    static var isAvailable: Bool { bundleURL != nil }

    private static var bundleURL: URL? {
        Bundle.main.url(forResource: "bundle", withExtension: "nshc", subdirectory: "nsh-perps")
    }

    private let page = NshAppView()
    private let walletHost: NshWalletHost
    private let marketID: String?
    private let backGesture = UIScreenEdgePanGestureRecognizer()
    private var interactiveDismissal: UIPercentDrivenInteractiveTransition?
    private var theme: String { traitCollection.userInterfaceStyle == .dark ? "dark" : "light" }
    private var locale: String { Bundle.main.preferredLocalizations.first ?? Locale.current.identifier }

    init(wallet: Web3Wallet, marketID: String? = nil) {
        walletHost = NshWalletHost(wallet: wallet)
        self.marketID = marketID
        super.init(nibName: nil, bundle: nil)
    }

    // Full screen so the module can turn to landscape, sliding in and out as a pushed page does.
    // The navigation controller stacks the pages that Mixin links open on top of the module.
    func present(from presenter: UIViewController?) {
        let navigationController = HomeNavigationController(rootViewController: self)
        navigationController.modalPresentationStyle = .fullScreen
        navigationController.transitioningDelegate = self
        presenter?.present(navigationController, animated: true)
    }

    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    override func loadView() {
        view = page
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if navigationController?.topViewController != self {
            navigationController?.setNavigationBarHidden(false, animated: animated)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        page.backgroundColor = R.color.background()
        backGesture.edges = .left
        backGesture.delegate = self
        backGesture.addTarget(self, action: #selector(swipeBack(_:)))
        page.addGestureRecognizer(backGesture)
        page.onError = { message in
            Logger.general.error(category: "NSH", message: message)
        }
        var params: [String: Any] = ["locale": locale, "theme": theme, "nativeImage": true]
        if let marketID {
            params["marketId"] = marketID
        }
        page.params = params
        page.locale = Locale(identifier: locale)
        page.register(component: "MixinImage") { NshImage(context: $0) }
        NotificationCenter.default.addObserver(self, selector: #selector(sendOrientation), name: SceneDelegate.orientationDidChange, object: nil)
        // NSH only writes console output to os_log; copy it into the logs users export.
        page.handle("mixin.log") { data, reply in
            reply.resolve()
            guard let data = data as? [String: Any], let message = data["message"] as? String else { return }
            switch data["level"] as? String {
            case "error":
                Logger.general.error(category: "NSHPerps", message: message)
            case "warn":
                Logger.general.warn(category: "NSHPerps", message: message)
            default:
                Logger.general.info(category: "NSHPerps", message: message)
            }
        }
        page.handle("mixin.close") { [weak self] _, reply in
            reply.resolve()
            self?.dismiss(animated: true)
        }
        page.handle("mixin.ready") { [weak self] _, reply in
            self?.sendConfiguration()
            self?.sendLifecycle()
            self?.sendOrientation()
            reply.resolve()
        }
        // Mixin links open the app's own pages, as they do in a web view; other pages open in Safari.
        // A payment link replies once its pages are closed, with whether the user paid.
        page.handle("mixin.openURL") { [weak self] data, reply in
            guard let self, let raw = (data as? [String: Any])?["url"] as? String,
                  let url = URL(string: raw), url.user == nil, url.password == nil else { return reply.reject("INVALID_REQUEST") }
            self.afterSheetsClose { [weak self] in
                guard let self else { return reply.reject("STALE_SESSION") }
                let payment = LinkPayment { isPaid in
                    reply.resolve(["opened": true, "paid": isPaid])
                }
                if UrlWindow.checkUrl(url: url, from: .module(payment)) {
                    return
                }
                payment.discard()
                guard url.scheme == "https", url.host != nil else { return reply.reject("INVALID_REQUEST") }
                self.present(SFSafariViewController(url: url), animated: true)
                reply.resolve(["opened": true, "paid": false])
            }
        }
        walletHost.install(on: page, presenter: self)
        let center = NotificationCenter.default
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.didEnterBackgroundNotification] {
            center.addObserver(self, selector: #selector(sendLifecycle), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(sendConfiguration), name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        do {
#if DEBUG
            // Set NSH_DEV_SERVER in the scheme to the address `nsh dev --server-only` prints, token included.
            if let server = ProcessInfo.processInfo.environment["NSH_DEV_SERVER"].flatMap(URL.init(string:)) {
                try page.connectDevServer(server)
                return
            }
#endif
            guard let url = Self.bundleURL else {
                throw CocoaError(.fileNoSuchFile)
            }
            try page.loadBundle(at: url)
        } catch {
            Logger.general.error(category: "NSH", message: error.localizedDescription)
            dismiss(animated: true)
        }
    }

    // NSH reports a sheet gone before UIKit has removed its controller. A page presented on that controller
    // would never show, so wait for it; a sheet the module keeps open delays the page by a second at most.
    private func afterSheetsClose(attempts: Int = 20, _ action: @escaping () -> Void) {
        guard attempts > 0, navigationController?.presentedViewController != nil else { return action() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return action() }
            self.afterSheetsClose(attempts: attempts - 1, action)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if isViewLoaded, traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            sendConfiguration()
        }
    }

    @objc private func sendConfiguration() {
        page.locale = Locale(identifier: locale)
        page.send("mixin.theme", ["scheme": theme])
        page.send("mixin.locale", ["locale": locale])
    }

    @objc private func sendOrientation() {
        guard let scene = page.window?.windowScene, traitCollection.userInterfaceIdiom == .phone else { return }
        let edge: String
        switch scene.interfaceOrientation {
        case .landscapeRight: edge = "left"
        case .landscapeLeft: edge = "right"
        default: edge = "top"
        }
        page.send("mixin.orientation", ["topEdge": edge])
    }

    @objc private func sendLifecycle() {
        let background = UIApplication.shared.applicationState == .background
        page.send("mixin.lifecycle", ["state": background ? "background" : "foreground"])
    }

    @objc private func swipeBack(_ gesture: UIScreenEdgePanGestureRecognizer) {
        let width = max(view.bounds.width, 1)
        let progress = max(0, min(1, gesture.translation(in: view).x / width))
        switch gesture.state {
        case .began:
            interactiveDismissal = UIPercentDrivenInteractiveTransition()
            dismiss(animated: true)
        case .changed:
            interactiveDismissal?.update(progress)
        case .ended:
            let velocity = gesture.velocity(in: view).x
            if velocity >= 0 && (progress > 0.5 || velocity > 500) {
                interactiveDismissal?.finish()
            } else {
                interactiveDismissal?.cancel()
            }
            interactiveDismissal = nil
        default:
            interactiveDismissal?.cancel()
            interactiveDismissal = nil
        }
    }

    // The module's NavStack is a UINavigationController inside the page.
    private func navigationStack(in view: UIView) -> UINavigationController? {
        if let stack = view.next as? UINavigationController {
            return stack
        }
        for subview in view.subviews {
            if let stack = navigationStack(in: subview) {
                return stack
            }
        }
        return nil
    }
}

extension NshViewController: UIGestureRecognizerDelegate {

    // Swiping from the edge leaves the module from its first page only: deeper pages swipe back
    // within the module, and a landscape chart keeps the edge for itself.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer == backGesture else { return true }
        guard view.bounds.width < view.bounds.height, transitionCoordinator == nil,
              navigationController?.topViewController == self,
              let stack = navigationStack(in: page) else { return false }
        return stack.viewControllers.count == 1 && stack.transitionCoordinator == nil
    }

    // As UIKit's own swipe back: scrolling waits until a swipe from the edge is ruled out.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gestureRecognizer == backGesture && other is UIPanGestureRecognizer
            && !(other is UIScreenEdgePanGestureRecognizer) && other.view?.isDescendant(of: page) == true
    }
}

extension NshViewController: UIViewControllerTransitioningDelegate {

    func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        NshSlideTransition(presenting: true)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        NshSlideTransition(presenting: false)
    }

    func interactionControllerForDismissal(using animator: UIViewControllerAnimatedTransitioning) -> UIViewControllerInteractiveTransitioning? {
        interactiveDismissal
    }
}

private final class NshSlideTransition: NSObject, UIViewControllerAnimatedTransitioning {

    private let presenting: Bool

    init(presenting: Bool) {
        self.presenting = presenting
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        0.35
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView
        let width = container.bounds.width
        let options: UIView.AnimationOptions = transitionContext.isInteractive ? .curveLinear : .curveEaseOut
        if presenting {
            guard let module = transitionContext.view(forKey: .to),
                  let controller = transitionContext.viewController(forKey: .to) else {
                return transitionContext.completeTransition(false)
            }
            let frame = transitionContext.finalFrame(for: controller)
            module.frame = frame.offsetBy(dx: width, dy: 0)
            container.addSubview(module)
            UIView.animate(withDuration: transitionDuration(using: transitionContext), delay: 0, options: options) {
                module.frame = frame
            } completion: { _ in
                transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
            }
        } else {
            guard let module = transitionContext.view(forKey: .from) else {
                return transitionContext.completeTransition(false)
            }
            // A full screen presentation hands back the view below to show again.
            let below = transitionContext.view(forKey: .to)
            if let below {
                container.insertSubview(below, belowSubview: module)
            }
            let frame = module.frame
            UIView.animate(withDuration: transitionDuration(using: transitionContext), delay: 0, options: options) {
                module.frame = frame.offsetBy(dx: width, dy: 0)
            } completion: { _ in
                let cancelled = transitionContext.transitionWasCancelled
                if cancelled {
                    below?.removeFromSuperview()
                }
                transitionContext.completeTransition(!cancelled)
            }
        }
    }
}
