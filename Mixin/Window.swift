import UIKit
import MixinClient

class Window: UIWindow {
    
    private weak var client: MixinClient?
    private var dismissMenuResponder: UIButton?
    
    private var notificationCenter: NotificationCenter {
        .default
    }
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        observeUserInterfaceStyleChangeNotification()
        refreshUserInterfaceStyle()
    }
    
    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        observeUserInterfaceStyleChangeNotification()
        refreshUserInterfaceStyle()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        observeUserInterfaceStyleChangeNotification()
        refreshUserInterfaceStyle()
    }
    
    deinit {
        notificationCenter.removeObserver(self)
    }
    
    func addDismissMenuResponder() {
        guard dismissMenuResponder == nil else {
            return
        }
        let responder = UIButton()
        responder.backgroundColor = .clear
        responder.frame = bounds
        responder.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        responder.addTarget(self, action: #selector(dismissMenu(_:)), for: .touchUpInside)
        addSubview(responder)
        self.dismissMenuResponder = responder
        notificationCenter.addObserver(self,
                                       selector: #selector(menuControllerWillHideMenu(_:)),
                                       name: UIMenuController.willHideMenuNotification,
                                       object: nil)
    }
    
    @objc private func dismissMenu(_ sender: Any) {
        UIMenuController.shared.hideMenu()
    }
    
    @objc private func menuControllerWillHideMenu(_ notification: Notification) {
        dismissMenuResponder?.removeFromSuperview()
        dismissMenuResponder = nil
        notificationCenter.removeObserver(self,
                                          name: UIMenuController.willHideMenuNotification,
                                          object: nil)
    }
    
    func updateUserInterfaceStyle(client: MixinClient?) {
        self.client = client
        refreshUserInterfaceStyle()
    }
    
    @objc private func refreshUserInterfaceStyle() {
        overrideUserInterfaceStyle = client?.userDefaults.user.userInterfaceStyle ?? .unspecified
    }
    
    private func observeUserInterfaceStyleChangeNotification() {
        let notifications = [
            AppGroupUserDefaults.User.didChangeUserInterfaceStyleNotification,
        ]
        for notification in notifications {
            notificationCenter.addObserver(self,
                                           selector: #selector(refreshUserInterfaceStyle),
                                           name: notification,
                                           object: nil)
        }
    }
    
}
