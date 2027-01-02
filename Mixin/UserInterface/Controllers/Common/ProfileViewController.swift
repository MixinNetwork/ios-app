import UIKit
import SDWebImage
import MixinClient

class ProfileViewController: ResizablePopupViewController {
    
    @IBOutlet weak var contentView: UIView!
    @IBOutlet weak var scrollView: UIScrollView!
    @IBOutlet weak var scrollViewContentView: UIView!
    @IBOutlet weak var headerView: UIView!
    @IBOutlet weak var avatarImageView: AvatarImageView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var badgeImageView: SDAnimatedImageView!
    @IBOutlet weak var subtitleLabel: IdentityNumberLabel!
    @IBOutlet weak var centerStackView: UIStackView!
    @IBOutlet weak var menuStackView: UIStackView!
    @IBOutlet weak var closeButton: UIButton!
    
    @IBOutlet weak var hideContentConstraint: NSLayoutConstraint!
    @IBOutlet weak var titleViewHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var menuStackViewTopConstraint: NSLayoutConstraint!
    
    var dismissPresentingViewControllerOnNavigation = false
    
    lazy var relationshipView = ProfileRelationshipView()
    lazy var descriptionView: ProfileDescriptionView = {
        let view = ProfileDescriptionView()
        view.label.delegate = self
        view.clipsToBounds = true
        descriptionViewIfLoaded = view
        return view
    }()
    lazy var shortcutView: ProfileShortcutView = {
        let view = ProfileShortcutView()
        shortcutViewIfLoaded = view
        return view
    }()
    lazy var circleItemView: CircleProfileMenuItemView = {
        let view = CircleProfileMenuItemView()
        view.button.addTarget(self, action: #selector(editCircle), for: .touchUpInside)
        return view
    }()
    
    weak var descriptionViewIfLoaded: ProfileDescriptionView?
    weak var shortcutViewIfLoaded: ProfileShortcutView?
    
    override var resizableScrollView: UIScrollView {
        scrollView
    }
    
    var conversationId: String {
        return ""
    }
    
    var conversationName: String {
        return ""
    }
    
    var isMuted: Bool {
        return false
    }
    
    let session: SignedInSession
    
    private lazy var resizeRecognizerDelegate = PopupResizeGestureCoordinator(scrollView: resizableScrollView)
    
    private var menuItemGroups = [[ProfileMenuItem]]()
    private var reusableMenuItemViews = Set<ProfileMenuItemView>()
    private var subordinateCircles: [UserStore.Circles.Summary]? {
        didSet {
            circleItemView.names = subordinateCircles?.map(\.name) ?? []
        }
    }
    
    private weak var editNameController: UIAlertController?
    private weak var avatarPreviewImageView: UIImageView?
    private weak var avatarPreviewBackgroundView: UIVisualEffectView?
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: R.nib.profileView.name, bundle: R.nib.profileView.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        contentView.addGestureRecognizer(resizeRecognizer)
        resizeRecognizer.delegate = resizeRecognizerDelegate
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let coordinator = transitionCoordinator,
           let imageView = avatarPreviewImageView,
           let backgroundView = avatarPreviewBackgroundView
        {
            let containerHeight = backgroundView.bounds.height
            coordinator.animate(alongsideTransition: { (context) in
                imageView.frame.origin.y = containerHeight
                backgroundView.effect = nil
                for view in backgroundView.contentView.subviews {
                    view.alpha = 0
                }
            }) { (_) in
                backgroundView.removeFromSuperview()
            }
        }
    }
    
    override func setNeedsSizeAppearanceUpdated(size: Size) {
        super.setNeedsSizeAppearanceUpdated(size: size)
        let toggleSizeButton = shortcutViewIfLoaded?.toggleSizeButton
        switch size {
        case .expanded:
            menuStackView.alpha = 1
            toggleSizeButton?.transform = CGAffineTransform(scaleX: 1, y: -1)
        case .compressed:
            menuStackView.alpha = 0
            toggleSizeButton?.transform = .identity
        case .unavailable:
            break
        }
    }
    
    override func preferredContentHeight(forSize size: Size) -> CGFloat {
        view.layoutIfNeeded()
        let totalHeight = presentingViewController?.view.bounds.height ?? view.window?.bounds.height ?? UIScreen.main.bounds.height
        let maxHeight = totalHeight - view.windowSafeAreaInsets.top
        switch size {
        case .expanded, .unavailable:
            return maxHeight
        case .compressed:
            let point = CGPoint(x: 0, y: centerStackView.bounds.maxY)
            let contentHeight = centerStackView.convert(point, to: scrollViewContentView).y + 6
            let height = titleViewHeightConstraint.constant + contentHeight + view.windowSafeAreaInsets.bottom
            return min(maxHeight, height)
        }
    }
    
    override func dismissAndPresent(_ viewController: UIViewController) {
        checkedDismiss(animated: true) { presentingViewController in
            presentingViewController.present(viewController, animated: true)
        }
    }
    
    override func dismissAndPush(_ viewController: UIViewController) {
        checkedDismiss(animated: true) { presentingViewController in
            UIApplication.shared.homeNavigationController?.pushViewController(viewController, animated: true)
        }
    }
    
    @IBAction func dismissAction(_ sender: Any) {
        dismiss(animated: true, completion: nil)
    }
    
    @IBAction func previewAvatar(_ sender: Any) {
        guard let image = avatarImageView.image else {
            return
        }
        guard let window = view.window else {
            return
        }
        let initialFrame = avatarImageView.convert(avatarImageView.bounds, to: window)
    
        let backgroundView = UIVisualEffectView(effect: nil)
        backgroundView.frame = window.bounds
        backgroundView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(backgroundView)
        avatarPreviewBackgroundView = backgroundView
             
        let dismissButton = UIButton()
        dismissButton.tintColor = R.color.icon_tint()
        dismissButton.setImage(R.image.ic_title_close(), for: .normal)
        dismissButton.isUserInteractionEnabled = false
        dismissButton.alpha = 0
        backgroundView.contentView.addSubview(dismissButton)
        dismissButton.snp.makeConstraints { (make) in
            make.width.height.equalTo(24)
            make.top.equalTo(backgroundView.safeAreaLayoutGuide.snp.top).offset(10)
            make.left.equalTo(20)
        }
        
        let imageView = UIImageView(frame: initialFrame)
        imageView.layer.cornerRadius = initialFrame.height / 2
        imageView.clipsToBounds = true
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        imageView.image = image
        imageView.alpha = 0
        backgroundView.contentView.addSubview(imageView)
        avatarPreviewImageView = imageView
        if parent != nil {
            let recognizer = UITapGestureRecognizer(target: self, action: #selector(dismissAvatar))
            backgroundView.addGestureRecognizer(recognizer)
        } else {
            backgroundView.isUserInteractionEnabled = false
            view.isUserInteractionEnabled = false
            hideContentConstraint.priority = .defaultHigh
        }
        UIView.animate(withDuration: 0.5, delay: 0, options: .overdampedCurve) {
            self.view.layoutIfNeeded()
            let width = window.bounds.width - 28 * 2
            imageView.bounds = CGRect(x: 0, y: 0, width: width, height: width)
            imageView.center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
            imageView.layer.cornerRadius = width / 2
            backgroundView.effect = .regularBlur
            dismissButton.alpha = 1
            imageView.alpha = 1
        }
    }
    
    // Checks if `presentingViewController` should be dismissed too
    func checkedDismiss(animated flag: Bool, completion: ((UIViewController) -> Void)? = nil) {
        if let top = presentingViewController,
            let bottom = top.presentingViewController,
            dismissPresentingViewControllerOnNavigation
        {
            top.dismiss(animated: flag) {
                bottom.dismiss(animated: flag) {
                    completion?(bottom)
                }
            }
        } else if let presentingViewController {
            presentingViewController.dismiss(animated: flag) {
                completion?(presentingViewController)
            }
        }
    }
    
    func presentEditNameController(title: String, text: String, placeholder: String, onChange: @escaping (String) -> Void) {
        var nameTextField: UITextField!
        let controller = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        controller.addTextField { (textField) in
            textField.text = text
            textField.placeholder = placeholder
            textField.addTarget(self, action: #selector(self.updateEditNameController(_:)), for: .editingChanged)
            nameTextField = textField
        }
        controller.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        controller.addAction(UIAlertAction(title: R.string.localizable.change(), style: .default, handler: { _ in
            guard let text = nameTextField.text else {
                return
            }
            onChange(text)
        }))
        present(controller, animated: true, completion: nil)
        editNameController = controller
    }
    
    func updateMuteInterval(inSeconds interval: Int64) {
        let client = session.client
        let id = conversationId
        let contactID = (self as? UserProfileViewController)?.user.userId
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task {
            do {
                let response = try await client.http.muteConversation(
                    conversationID: id,
                    contactID: contactID,
                    duration: interval,
                )
                try Task.checkCancellation()
                try await client.conversations.updateMuteUntil(
                    response.muteUntil,
                    conversationID: id,
                    contactID: contactID,
                )
                didUpdateMuteUntil(response.muteUntil)
                let toastMessage: String
                if interval == MuteInterval.none {
                    toastMessage = R.string.localizable.unmuted()
                } else if let date = DateFormatter.dateSimple.string(fromRFC3339: response.muteUntil) {
                    toastMessage = R.string.localizable.mute_until(date)
                } else {
                    toastMessage = R.string.localizable.muted()
                }
                hud.set(style: .notification, text: toastMessage)
            } catch {
                hud.set(style: .error, text: error.localizedDescription)
            }
            hud.scheduleAutoHidden()
        }
    }
    
    func didUpdateMuteUntil(_ muteUntil: String) {
        
    }
    
    func reloadMenu(groups: [[ProfileMenuItem]]) {
        let removeFromSuperview = { (view: UIView) in
            view.removeFromSuperview()
        }
        reusableMenuItemViews.forEach(removeFromSuperview)
        menuStackView.subviews.forEach(removeFromSuperview)
        
        self.menuItemGroups = groups
        for group in groups {
            let stackView = UIStackView()
            stackView.axis = .vertical
            for (index, item) in group.enumerated() {
                let view = dequeueReusableMenuItemView()
                view.item = item
                view.target = self
                var maskedCorners: CACornerMask = []
                if index == group.startIndex {
                    maskedCorners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner])
                }
                if index == group.endIndex - 1 {
                    maskedCorners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
                }
                view.button.layer.maskedCorners = maskedCorners
                stackView.addArrangedSubview(view)
            }
            menuStackView.addArrangedSubview(stackView)
        }
    }
    
    func reloadCircles(conversationId: String, userId: String?) {
        let client = session.client
        Task { [weak self] in
            let circles = try? await client.circles.summaries(conversationID: conversationId, userID: userId)
            self?.subordinateCircles = circles?.filter(\.containsConversation)
        }
    }
    
}

// MARK: - CoreTextLabelDelegate
extension ProfileViewController: CoreTextLabelDelegate {
    
    func coreTextLabel(_ label: CoreTextLabel, didSelectURL url: URL) {
        let conversationId = self.conversationId
        dismiss(animated: true) {
            guard let navigationController = UIApplication.shared.homeNavigationController else {
                return
            }
            guard !self.openUrlOutsideApplication(url) else {
                return
            }
            if !self.session.urlRouter.open(url, from: .other) {
                navigationController.pushWebViewController(
                    context: .init(conversationID: conversationId, initialURL: url)
                )
            }
        }
    }
    
    func coreTextLabel(_ label: CoreTextLabel, didLongPressOnURL url: URL) {
        let alert = UIAlertController(title: url.absoluteString, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: R.string.localizable.open_url(), style: .default, handler: { [weak self] (_) in
            self?.coreTextLabel(label, didSelectURL: url)
        }))
        alert.addAction(UIAlertAction(title: R.string.localizable.copy(), style: .default, handler: { (_) in
            UIPasteboard.general.string = url.absoluteString
            showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
        }))
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }
    
}

// MARK: - Actions
extension ProfileViewController {
    
    @objc func changeChatBackground() {
        let controller = PreviewWallpaperViewController.instance(session: session, scope: .conversation(conversationId))
        dismissAndPush(controller)
    }
    
    @objc func toggleSize(_ sender: UIButton) {
        size = size.opposite
        let animator = makeSizeAnimator(destination: size)
        animator.startAnimation()
    }
    
    @objc func mute() {
        let alert = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: R.string.localizable.hour_count(8), style: .default, handler: { (_) in
            self.updateMuteInterval(inSeconds: MuteInterval.eightHours)
        }))
        alert.addAction(UIAlertAction(title: R.string.localizable.one_week(), style: .default, handler: { (_) in
            self.updateMuteInterval(inSeconds: MuteInterval.oneWeek)
        }))
        alert.addAction(UIAlertAction(title: R.string.localizable.one_year(), style: .default, handler: { (_) in
            self.updateMuteInterval(inSeconds: MuteInterval.oneYear)
        }))
        if isMuted {
            alert.addAction(UIAlertAction(title: R.string.localizable.unmute(), style: .default, handler: { (_) in
                self.updateMuteInterval(inSeconds: MuteInterval.none)
            }))
        }
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }
    
    @objc func clearChat() {
        let conversationId = self.conversationId
        let title: String
        if self is GroupProfileViewController {
            title = R.string.localizable.clear_group_chat_confirmation(conversationName)
        } else {
            title = R.string.localizable.clear_contact_chat_confirmation(conversationName)
        }
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.clear_chat(), style: .destructive, handler: { (_) in
            self.dismiss(animated: true, completion: nil)
            let client = self.session.client
            Task {
                do {
                    try await client.withMessaging { try await $0.clearChat(conversationID: conversationId) }
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.cleared())
                } catch {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }))
        present(alert, animated: true, completion: nil)
    }
    
    @objc func editCircle() {
        let circles = subordinateCircles ?? []
        let ownerId = (self as? UserProfileViewController)?.user.userId
        let client = session.client
        let vc = ConversationCircleEditorViewController(
            client: client,
            name: conversationName,
            conversationID: conversationId,
            ownerID: ownerId,
            subordinateCircles: circles,
        )
        dismissAndPush(vc)
    }
    
}

// MARK: - Private works
extension ProfileViewController {
    
    @objc private func dismissAvatar() {
        guard let imageView = avatarPreviewImageView, let backgroundView = avatarPreviewBackgroundView else {
            return
        }
        let containerHeight = backgroundView.bounds.height
        UIView.animate(withDuration: 0.3) {
            imageView.frame.origin.y = containerHeight
            backgroundView.effect = nil
            for view in backgroundView.contentView.subviews {
                view.alpha = 0
            }
        } completion: { _ in
            backgroundView.removeFromSuperview()
        }
    }
    
    @objc private func updateEditNameController(_ textField: UITextField) {
        let textIsEmpty = textField.text?.isEmpty ?? true
        editNameController?.actions[1].isEnabled = !textIsEmpty
    }
    
    private func dequeueReusableMenuItemView() -> ProfileMenuItemView {
        if let view = reusableMenuItemViews.first(where: { $0.superview == nil }) {
            return view
        } else {
            let view = ProfileMenuItemView()
            reusableMenuItemViews.insert(view)
            return view
        }
    }
    
}
