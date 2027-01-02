import MixinClient
import Alamofire
import Zip
import UIKit
import MixinFoundation
import MobileCoreServices
import AVKit
import SDWebImage
import MessagingEngine
import MixinStorage
import MixinTransport

final class ConversationViewController: UIViewController {
    
    static var positions = [String: Position]()
    static var allowReportSingleMessage = false
    
    @IBOutlet weak var titleStackView: UIStackView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var opponentUserBadgeView: SDAnimatedImageView!
    @IBOutlet weak var disappearingImageView: UIImageView!
    @IBOutlet weak var subtitleLabel: UILabel!
    @IBOutlet weak var loadingView: ActivityIndicatorView!
    
    @IBOutlet weak var wallpaperImageView: WallpaperImageView!
    @IBOutlet weak var tableView: ConversationTableView!
    @IBOutlet weak var accessoryButtonsWrapperView: HittestBypassWrapperView!
    @IBOutlet weak var mentionWrapperView: UIView!
    @IBOutlet weak var mentionCountLabel: InsetLabel!
    @IBOutlet weak var scrollToBottomWrapperView: UIView!
    @IBOutlet weak var scrollToBottomButton: UIButton!
    @IBOutlet weak var unreadBadgeLabel: InsetLabel!
    @IBOutlet weak var announcementBadgeView: UIView!
    @IBOutlet weak var inputWrapperView: UIView!
    @IBOutlet weak var inputWrapperTopShadowView: TopShadowView!
    
    @IBOutlet weak var mentionWrapperHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var scrollToBottomWrapperHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var accessoryButtonsWrapperTopConstraint: NSLayoutConstraint!
    @IBOutlet weak var accessoryButtonsWrapperBottomConstraint: NSLayoutConstraint!
    @IBOutlet weak var announcementBadgeHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var inputWrapperHeightConstraint: NSLayoutConstraint!
    @IBOutlet weak var showInputWrapperConstraint: NSLayoutConstraint!
    @IBOutlet weak var hideInputWrapperConstraint: NSLayoutConstraint!
    
    var client: MixinClient {
        dataSource.client
    }
    var dataSource: ConversationDataSource!
    var composer: ConversationMessageComposer!
    var conversationId: String {
        return dataSource.conversationId
    }
    var statusBarHidden = false {
        didSet {
            setNeedsStatusBarAppearanceUpdate()
        }
    }
    
    override var prefersStatusBarHidden: Bool {
        return statusBarHidden
    }
    
    override var canBecomeFirstResponder: Bool {
        true
    }
    
    // Margin to navigation title bar
    private let minInputWrapperTopMargin: CGFloat = {
        if ScreenHeight.current <= .short {
            return 60
        } else {
            return 112
        }
    }()
    
    private let lastMessageBottomMarginHeight: CGFloat = 10
    
    private let showScrollToBottomButtonThreshold: CGFloat = 150
    private let loadMoreMessageThreshold = 20
    private let animationDuration: TimeInterval = 0.3
    private let fastReplyConfirmedDistance: CGFloat = 30
    private let fastReplyMaxDistance: CGFloat = 60
    private let feedback = UIImpactFeedbackGenerator()
    private let pinMessageBannerHeight: CGFloat = 60
    
    private var ownerUser: UserItem?
    private var quotingMessageId: String?
    private var isAppearanceAnimating = true
    private var adjustTableViewContentOffsetWhenInputWrapperHeightChanges = true
    private var didManuallyStoppedTableViewDecelerating = false
    private var numberOfParticipants: Int?
    private var isMember = true
    private var messageIdToFlashAfterAnimationFinished: String?
    private var tapRecognizer: UITapGestureRecognizer!
    private var reportRecognizer: UILongPressGestureRecognizer!
    private var resizeInputRecognizer: ResizeInputWrapperGestureRecognizer!
    private var fastReplyRecognizer: FastReplyGestureRecognizer!
    private var textPreviewRecognizer: UITapGestureRecognizer!
    private var conversationInputViewController: ConversationInputViewController!
    private var previewDocumentController: UIDocumentInteractionController?
    private var previewDocumentMessageId: String?
    private var inviterID: String?
    private var isShowingKeyboard = false
    private(set) var session: SignedInSession!
    private var eventTask: Task<Void, Never>?
    private var groupCallIndicatorCenterYConstraint: NSLayoutConstraint?
    private var makeInputTextViewFirstResponderOnAppear = false
    private var canPinMessages = false
    private var pinnedMessageIds = Set<String>()
    private var lastMentionCandidate: String?
    private var keyboardInputConstraints: [NSLayoutConstraint] = []
    
    private weak var titleView: UIView!
    private weak var avatarImageView: AvatarImageView!
    private weak var pinMessageBannerViewIfLoaded: PinMessageBannerView?
    private weak var groupCallIndicatorViewIfLoaded: GroupCallIndicatorView?
    
    private lazy var userHandleViewController = R.storyboard.chat.user_handle()!
    private lazy var multipleSelectionActionView = R.nib.multipleSelectionActionView(withOwner: self)!
    private lazy var announcementBadgeContentView = R.nib.announcementBadgeContentView(withOwner: self)!
    
    private lazy var strangerHintView: StrangerHintView = {
        let view = R.nib.strangerHintView(withOwner: nil)!
        view.blockButton.addTarget(self, action: #selector(blockAction(_:)), for: .touchUpInside)
        view.addContactButton.addTarget(self, action: #selector(addContactAction(_:)), for: .touchUpInside)
        return view
    }()
    
    private lazy var appReceptionView: AppReceptionView = {
        let view = R.nib.appReceptionView(withOwner: nil)!
        view.openHomePageButton.addTarget(conversationInputViewController,
                                          action: #selector(ConversationInputViewController.openOpponentAppAction(_:)),
                                          for: .touchUpInside)
        view.greetingButton.addTarget(self, action: #selector(greetAppAction(_:)), for: .touchUpInside)
        return view
    }()
    
    private lazy var invitationHintView: InvitationHintView = {
        let view = R.nib.invitationHintView(withOwner: nil)!
        view.exitButton.addTarget(self, action: #selector(exitGroupAndReportInviterAction(_:)), for: .touchUpInside)
        return view
    }()
    
    private lazy var groupCallIndicatorView: GroupCallIndicatorView = {
        let indicator = R.nib.groupCallIndicatorView(withOwner: self)!
        indicator.isHidden = true
        if let banner = pinMessageBannerViewIfLoaded {
            view.insertSubview(indicator, aboveSubview: banner)
        } else {
            view.addSubview(indicator)
        }
        indicator.snp.makeConstraints { (make) in
            make.trailing.equalToSuperview()
        }
        let constraint = indicator.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        constraint.constant = groupCallIndicatorCenterYLimitation.min
        constraint.isActive = true
        
        groupCallIndicatorViewIfLoaded = indicator
        groupCallIndicatorCenterYConstraint = constraint
        return indicator
    }()
    
    private lazy var pinMessageBannerView: PinMessageBannerView = {
        let banner = R.nib.pinMessageBannerView(withOwner: nil)!
        banner.messageLabel.font = session.messageFonts.current.cardSubtitle
        banner.isHidden = true
        banner.delegate = self
        if let indicator = groupCallIndicatorViewIfLoaded {
            view.insertSubview(banner, belowSubview: indicator)
        } else {
            view.addSubview(banner)
        }
        banner.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.left.right.equalTo(0)
            make.height.equalTo(pinMessageBannerHeight)
        }
        pinMessageBannerViewIfLoaded = banner
        return banner
    }()
    
    private var unreadBadgeValue: Int = 0 {
        didSet {
            guard unreadBadgeValue != oldValue else {
                return
            }
            unreadBadgeLabel.isHidden = unreadBadgeValue <= 0
            unreadBadgeLabel.text = unreadBadgeValue <= 99 ? String(unreadBadgeValue) : "99+"
        }
    }
    
    // Element is message_id
    private var mentionScrollingDestinations: [String] = [] {
        didSet {
            let wrapperAlpha: CGFloat
            if mentionScrollingDestinations.isEmpty {
                mentionWrapperHeightConstraint.constant = 5
                mentionCountLabel.isHidden = true
                wrapperAlpha = 0
            } else {
                mentionWrapperHeightConstraint.constant = 48
                mentionCountLabel.text = "\(mentionScrollingDestinations.count)"
                mentionCountLabel.isHidden = false
                wrapperAlpha = 1
            }
            UIView.animate(withDuration: 0.3) {
                self.mentionWrapperView.alpha = wrapperAlpha
                self.view.layoutIfNeeded()
            }
        }
    }
    
    private var isUserHandleHidden = true {
        didSet {
            if isUserHandleHidden {
                if userHandleViewController.isViewLoaded {
                    userHandleViewController.view.isHidden = true
                }
                inputWrapperTopShadowView.alpha = 0
            } else {
                loadUserHandleAsChildIfNeeded()
                userHandleViewController.view.isHidden = false
                inputWrapperTopShadowView.alpha = 1
            }
        }
    }
    
    private var followsKeyboard: Bool {
        !keyboardInputConstraints.isEmpty && inputWrapperHeightConstraint.priority == .almostInexist
    }
    
    private var maxInputWrapperHeight: CGFloat {
        view.bounds.height
            - view.safeAreaInsets.top
            - minInputWrapperTopMargin
    }
    
    private var groupCallIndicatorCenterYLimitation: (min: CGFloat, max: CGFloat) {
        let min: CGFloat
        if let banner = pinMessageBannerViewIfLoaded, !banner.isHidden {
            min = pinMessageBannerHeight + 33
        } else {
            min = 30
        }
        let max = inputWrapperView.frame.minY - view.safeAreaInsets.top - 30
        return (min, max)
    }
    
    deinit {
        eventTask?.cancel()
        if let dataSource {
            dataSource.client.userDefaults.user.modify(.currentConversationID) { current in
                if current == dataSource.conversationId {
                    current = nil
                }
            }
        }
        NotificationCenter.default.removeObserver(self)
    }
    
    // MARK: - Factory
    class func instance(session: SignedInSession, conversation: ConversationItem) -> ConversationViewController {
        instance(session: session, conversation: conversation, highlight: nil)
    }
    
    class func instance(
        session: SignedInSession,
        conversation: ConversationItem,
        highlight: ConversationDataSource.Highlight?,
    ) -> ConversationViewController {
        let controller = R.storyboard.chat.conversation()!
        let dataSource = ConversationDataSource(
            client: session.client,
            messageFonts: session.messageFonts,
            conversation: conversation,
            highlight: highlight,
            ownerUser: nil,
        )
        controller.session = session
        controller.dataSource = dataSource
        controller.composer = ConversationMessageComposer(dataSource: dataSource, ownerUser: nil)
        return controller
    }
    
    class func instance(session: SignedInSession, ownerUser: UserItem) -> ConversationViewController {
        let userID = session.client.userID
        let id = UUID.uniqueObjectIDString(min(userID, ownerUser.userId) + max(userID, ownerUser.userId))
        let conversation = ConversationItem(ownerUser: ownerUser, id: id)
        let controller = instance(session: session, conversation: conversation)
        controller.ownerUser = ownerUser
        controller.composer.ownerUser = ownerUser
        return controller
    }
    
    // MARK: - Life cycle
    override func viewDidLoad() {
        super.viewDidLoad()
        guard dataSource != nil else {
            return
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(messageFontsDidChange),
            name: MessageFontSet.didChange,
            object: session.messageFonts,
        )
        
        let titleView = R.nib.conversationTitleView(withOwner: self)!
        titleView.addTarget(self, action: #selector(profileAction(_:)), for: .touchUpInside)
        let avatarImageView = AvatarImageView()
        avatarImageView.layer.cornerRadius = 18
        avatarImageView.layer.masksToBounds = true
        navigationItem.standardAppearance = .general
        navigationItem.scrollEdgeAppearance = .general
        navigationItem.compactAppearance = .general
        navigationItem.compactScrollEdgeAppearance = .general
        navigationItem.titleView = titleView
        navigationItem.rightBarButtonItem = {
            let avatarButton = UIButton(type: .custom)
            avatarButton.addSubview(avatarImageView)
            avatarImageView.isUserInteractionEnabled = false
            avatarImageView.snp.makeConstraints { make in
                make.center.equalToSuperview()
                make.width.height.equalTo(36)
            }
            avatarButton.snp.makeConstraints { make in
                make.width.height.equalTo(36)
            }
            avatarButton.addTarget(self, action: #selector(profileAction(_:)), for: .touchUpInside)
            return UIBarButtonItem(customView: avatarButton)
        }()
        self.titleView = titleView
        self.avatarImageView = avatarImageView
        
        wallpaperImageView.snp.makeConstraints { (make) in
            make.height.equalTo(UIScreen.main.bounds.height)
        }
        wallpaperImageView.wallpaper = Wallpaper.wallpaper(for: .conversation(conversationId), client: client)
        tableView.snp.makeConstraints { (make) in
            make.height.equalTo(UIScreen.main.bounds.height)
        }
        showLoading()
        if let swipeBackRecognizer = navigationController?.interactivePopGestureRecognizer {
            tableView.gestureRecognizers?.forEach {
                $0.require(toFail: swipeBackRecognizer)
            }
        }
        if let conversation = dataSource?.conversation {
            titleLabel.text = conversation.getConversationName()
        } else if let ownerUser = ownerUser {
            titleLabel.text = ownerUser.fullName
        }
        
        reportRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(showReportMenuAction))
        reportRecognizer.minimumPressDuration = 2
        titleView.addGestureRecognizer(reportRecognizer)
        
        fastReplyRecognizer = FastReplyGestureRecognizer(target: self, action: #selector(fastReplyAction(_:)))
        fastReplyRecognizer.delegate = self
        tableView.addGestureRecognizer(fastReplyRecognizer)
        
        tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(tapAction(_:)))
        tapRecognizer.delegate = self
        tableView.addGestureRecognizer(tapRecognizer)
        
        textPreviewRecognizer = UITapGestureRecognizer(target: self, action: #selector(presentTextPreviewAction(_:)))
        textPreviewRecognizer.numberOfTapsRequired = 2
        textPreviewRecognizer.delegate = self
        tableView.addGestureRecognizer(textPreviewRecognizer)
        
        tableView.dataSource = self
        tableView.delegate = self
        
        mentionCountLabel.contentInset = UIEdgeInsets(top: 1, left: 6, bottom: 1, right: 6)
        unreadBadgeLabel.contentInset = UIEdgeInsets(top: 1, left: 6, bottom: 1, right: 6)
        if dataSource.category == .group {
            let hasUnreadAnnouncement = self.client.userDefaults.user[.hasUnreadAnnouncement][conversationId] ?? false
            if hasUnreadAnnouncement {
                updateAnnouncementBadge(announcement: dataSource.conversation.announcement)
            } else {
                updateAnnouncementBadge(announcement: nil)
            }
        } else {
            showScamAnnouncementIfNeeded()
        }
        var needsAsyncContactLoad = false
        if dataSource.category == .contact {
            do {
                let ownerID = dataSource.conversation.ownerId
                let (local, owner) = try client.readChatSync { db in
                    try (
                        db.conversation(ConversationItem.self, id: conversationId),
                        db.user(UserItem.self, id: ownerID),
                    )
                }
                if let local {
                    dataSource.update(conversation: local)
                    composer.expireIn = local.expireIn
                }
                if let owner {
                    ownerUser = owner
                    composer.ownerUser = owner
                }
            } catch {
                needsAsyncContactLoad = true
                if !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.error(category: "Chat", message: "\(error)")
                }
            }
        }
        dataSource.ownerUser = ownerUser
        dataSource.tableView = tableView
        updateStrangerActionView()
        inputWrapperView.isHidden = false
        updateNavigationBar()
        updateNavigationBarHeightAndTableViewTopInset()
        conversationInputViewController = ConversationInputViewController.instance(messageFonts: session.messageFonts)
        addChild(conversationInputViewController)
        inputWrapperView.addSubview(conversationInputViewController.view)
        conversationInputViewController.view.snp.makeConstraints({ (make) in
            make.edges.equalToSuperview()
        })
        conversationInputViewController.didMove(toParent: self)
        if #available(iOS 17, *) {
            let guide = view.keyboardLayoutGuide
            guide.usesBottomSafeArea = false
            let bottom = conversationInputViewController.inputBarView.bottomAnchor
            let keyboardConstraint = bottom.constraint(
                equalTo: guide.topAnchor,
                constant: -conversationInputViewController.keyboardSpacing,
            )
            keyboardConstraint.priority = .defaultHigh
            keyboardInputConstraints = [
                keyboardConstraint,
                bottom.constraint(
                    lessThanOrEqualTo: guide.topAnchor,
                    constant: -conversationInputViewController.keyboardSpacing
                ),
                bottom.constraint(
                    lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor
                ),
                bottom.constraint(
                    lessThanOrEqualTo: view.bottomAnchor,
                    constant: -conversationInputViewController.minimumBottomSpacing,
                ),
            ]
            updateInputLayoutMode()
        }
        if #available(iOS 26, *) {
            setContentScrollView(tableView, for: .top)
            tableView.topEdgeEffect.style = .soft
            let interaction = UIScrollEdgeElementContainerInteraction()
            interaction.scrollView = tableView
            interaction.edge = .bottom
            inputWrapperView.addInteraction(interaction)
            tableView.bottomEdgeEffect.style = .soft
        }
        if dataSource.category == .group {
            updateSubtitleAndInputBar()
            conversationInputViewController.detectsMentionToken = true
        } else if let user = ownerUser {
            conversationInputViewController.inputBarView.isHidden = false
            conversationInputViewController.update(opponentUser: user)
            conversationInputViewController.detectsMentionToken = user.isBot
        }
        client.userDefaults.user[.currentConversationID] = conversationId
        eventTask = Task { @MainActor [weak self, client] in
            for await event in await client.events() {
                guard !Task.isCancelled else {
                    return
                }
                self?.receive(event)
            }
        }
        if needsAsyncContactLoad {
            conversationInputViewController.view.isUserInteractionEnabled = false
            Task { [weak self, client, conversationId, ownerID = dataSource.conversation.ownerId] in
                do {
                    let (local, owner) = try await client.readChat { db in
                        try (db.conversation(ConversationItem.self, id: conversationId), db.user(UserItem.self, id: ownerID))
                    }
                    guard let self else {
                        return
                    }
                    if let local {
                        apply(local)
                    }
                    if let owner {
                        apply(owner)
                    }
                } catch {
                    if !MixinClientError.isLifecycleInterruption(error) {
                        client.logs.general.error(category: "Chat", message: "\(error)")
                    }
                }
                guard let self else {
                    return
                }
                conversationInputViewController.view.isUserInteractionEnabled = true
                dataSource.initData { [weak self] in
                    self?.finishInitialLoading()
                }
            }
        } else {
            dataSource.initData { [weak self] in
                self?.finishInitialLoading()
            }
        }
        
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(didAddMessageOutOfBounds(_:)), name: ConversationDataSource.newMessageOutOfVisibleBoundsNotification, object: dataSource)
        center.addObserver(self, selector: #selector(audioMessagePlayingManagerWillPlayNextNode(_:)), name: AudioMessagePlayingManager.willPlayNextNotification, object: session.audioMessagePlayer)
        center.addObserver(self, selector: #selector(keyboardWillShow(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        center.addObserver(self, selector: #selector(wallpaperDidChange), name: Wallpaper.wallpaperDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(applicationDidBecomeActive(_:)), name: UIApplication.didBecomeActiveNotification, object: nil)
        
        if dataSource.category == .group {
            updateGroupCallIndicatorViewHidden()
            session.calls.membersManager.loadMembers(forConversationWith: conversationId)
            center.addObserver(
                self,
                selector: #selector(groupCallMembersDidChange(_:)),
                name: GroupCallMembersManager.membersDidChangeNotification,
                object: session.calls.membersManager,
            )
            center.addObserver(
                self,
                selector: #selector(updateGroupCallIndicatorViewHidden),
                name: CallPresenter.didActivateCallNotification,
                object: session.callPresenter,
            )
            center.addObserver(
                self,
                selector: #selector(updateGroupCallIndicatorViewHidden),
                name: CallPresenter.didDeactivateCallNotification,
                object: session.callPresenter,
            )
        }
        
        if !dataSource.conversation.isExpirationResolved {
            Task { [weak self, client, conversationId] in
                let expiration: Int64
                do {
                    expiration = try await client.http.conversations(id: conversationId).expireIn
                } catch HTTPClient.HTTPClientError.response(.notFound) {
                    expiration = ConversationItem.defaultExpirationDuration
                } catch {
                    return
                }
                guard let self, !dataSource.conversation.isExpirationResolved else {
                    return
                }
                let conversation = dataSource.conversation
                conversation.expireIn = expiration
                conversation.isExpirationResolved = true
                apply(conversation)
            }
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard dataSource != nil else {
            return
        }
        isAppearanceAnimating = true
        if makeInputTextViewFirstResponderOnAppear {
            conversationInputViewController.textView.becomeFirstResponder()
            makeInputTextViewFirstResponderOnAppear = false
        }
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard dataSource != nil else {
            navigationController?.popViewController(animated: false)
            return
        }
        isAppearanceAnimating = false
        if let user = self.ownerUser {
            client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client, id = user.userId] in
                try await client.withMessaging { await $0.refreshUsers(ids: [id]) }
            }
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        if dataSource != nil, conversationInputViewController.textView.isFirstResponder {
            makeInputTextViewFirstResponderOnAppear = true
        }
        super.viewWillDisappear(animated)
        isAppearanceAnimating = true
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard dataSource != nil else {
            return
        }
        session.audioMessagePlayer.stop()
        if let visibleIndexPaths = tableView.indexPathsForVisibleRows {
            if let lastIndexPath = dataSource?.lastIndexPath, visibleIndexPaths.contains(lastIndexPath), tableView.rectForRow(at: lastIndexPath).origin.y < tableView.contentOffset.y + tableView.frame.height - tableView.contentInset.bottom {
                ConversationViewController.positions[conversationId] = nil
            } else {
                for indexPath in visibleIndexPaths {
                    guard let message = dataSource?.viewModel(for: indexPath)?.message, message.category != MessageCategory.extUnread.rawValue else {
                        continue
                    }
                    let rect = tableView.rectForRow(at: indexPath)
                    let offset = tableView.contentInset.top + tableView.contentOffset.y - rect.origin.y
                    let position = Position(messageId: message.messageId, offset: offset)
                    ConversationViewController.positions[conversationId] = position
                    break
                }
            }
        }
        if parent == nil {
            dataSource?.cancelMessageProcessing()
        }
        dataSource.markConversationRead(id: conversationId)
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard dataSource != nil else {
            return
        }
        guard followsKeyboard else {
            return
        }
        let height = view.bounds.maxY - inputWrapperView.frame.minY
        guard abs(tableView.contentInset.bottom - height - lastMessageBottomMarginHeight) > 0.1 else {
            return
        }
        updateTableViewBottomInset(bottomBarHeight: height)
    }
    
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        guard dataSource != nil else {
            return
        }
        updateNavigationBarHeightAndTableViewTopInset()
    }
    
    /// Messages are not marked as read while the app is inactive, e.g. when opened from a notification.
    @objc private func applicationDidBecomeActive(_ notification: Notification) {
        // If the initial page is still loading, the data source marks them once it's loaded.
        // Marking earlier would lose the position of the first unread message.
        guard dataSource.didLoadInitialPage, navigationController?.topViewController === self else {
            return
        }
        dataSource.markConversationRead(id: conversationId)
    }
    
    @objc private func messageFontsDidChange() {
        pinMessageBannerViewIfLoaded?.messageLabel.font = session.messageFonts.current.cardSubtitle
        let messageId: String?
        if let indexPath = dataSource.focusIndexPath {
            messageId = dataSource.viewModel(for: indexPath)?.message.messageId
        } else {
            messageId = nil
        }
        dataSource.reload(
            initialMessageId: messageId,
            prepareBeforeReload: nil,
            completion: nil,
            animatedReloading: false,
        )
    }
    
    // MARK: - Actions
    @IBAction func profileAction(_ sender: Any) {
        if let dataSource = dataSource, dataSource.category == .group {
            let vc = GroupProfileViewController(session: session, conversation: dataSource.conversation,
                                                numberOfParticipants: numberOfParticipants,
                                                isMember: isMember)
            present(vc, animated: true, completion: nil)
        } else if let user = ownerUser {
            let vc = UserProfileViewController(session: session, user: user)
            present(vc, animated: true, completion: nil)
        }
    }
    
    @IBAction func backAction(_ sender: Any) {
        navigationController?.popViewController(animated: true)
    }
    
    @IBAction func scrollToBottomAction(_ sender: Any) {
        unreadBadgeValue = 0
        if let quotingMessageId = quotingMessageId, let indexPath = dataSource?.indexPath(where: { $0.messageId == quotingMessageId }) {
            self.quotingMessageId = nil
            scheduleCellBackgroundFlash(messageId: quotingMessageId)
            tableView.scrollToRow(at: indexPath, at: .middle, animated: true)
        } else if let quotingMessageId = quotingMessageId {
            Task { [weak self, client] in
                guard let self, (try? await client.messages.messageExists(id: quotingMessageId)) == true else {
                    self?.dataSource.scrollToFirstUnreadMessageOrBottom()
                    return
                }
                self.quotingMessageId = nil
                self.messageIdToFlashAfterAnimationFinished = quotingMessageId
                self.reloadWithMessageId(quotingMessageId, scrollUpwards: true)
            }
        } else {
            dataSource?.scrollToFirstUnreadMessageOrBottom()
        }
    }
    
    @IBAction func scrollToMentionAction(_ sender: Any) {
        guard let id = mentionScrollingDestinations.first else {
            return
        }
        if let indexPath = dataSource?.indexPath(where: { $0.messageId == id }) {
            mentionScrollingDestinations.removeFirst()
            scheduleCellBackgroundFlash(messageId: id)
            tableView.scrollToRow(at: indexPath, at: .middle, animated: true)
        } else {
            Task { [weak self, client] in
                guard let self, (try? await client.messages.messageExists(id: id)) == true else {
                    return
                }
                self.mentionScrollingDestinations.removeAll { $0 == id }
                self.messageIdToFlashAfterAnimationFinished = id
                self.reloadWithMessageId(id, scrollUpwards: true)
            }
        }
    }
    
    @IBAction func multipleSelectionAction(_ sender: Any) {
        switch multipleSelectionActionView.intent {
        case .forward:
            let messages = dataSource.selectedViewModels.values
                .map({ $0.message })
                .sorted(by: { $0.createdAt < $1.createdAt })
            let containsTranscriptMessage = messages.contains {
                $0.category.hasSuffix("_TRANSCRIPT")
            }
            if messages.count == 1 || containsTranscriptMessage {
                let vc = MessageReceiverViewController(session: self.session, content: .messages(messages))
                navigationController?.pushViewController(vc, animated: true)
            } else {
                let alert = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
                alert.addAction(UIAlertAction(title: R.string.localizable.one_by_one_forward(), style: .default, handler: { (_) in
                    let vc = MessageReceiverViewController(session: self.session, content: .messages(messages))
                    self.navigationController?.pushViewController(vc, animated: true)
                }))
                alert.addAction(UIAlertAction(title: R.string.localizable.combine_and_forward(), style: .default, handler: { (_) in
                    let vc = MessageReceiverViewController(session: self.session, content: .transcript(messages))
                    self.navigationController?.pushViewController(vc, animated: true)
                }))
                alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
                present(alert, animated: true, completion: nil)
            }
        case .delete:
            let viewModels = dataSource.selectedViewModels.values.map({ $0 })
            let controller = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
            let canRecallOthersMessages = dataSource.canEditExpiration
            if viewModels.allSatisfy({ model in
                let message = model.message
                return (message.userId == client.userID || canRecallOthersMessages)
                    && UserStore.canRecall(category: message.category, status: message.status, createdAt: message.createdAt)
            }) {
                controller.addAction(UIAlertAction(title: R.string.localizable.delete_for_everyone(), style: .destructive, handler: { (_) in
                    if self.client.userDefaults.user[.hasShownRecallTips] {
                        self.deleteForEveryone(viewModels: viewModels)
                    } else {
                        self.showRecallTips(viewModels: viewModels)
                    }
                }))
            }
            controller.addAction(UIAlertAction(title: R.string.localizable.delete_for_me(), style: .destructive, handler: { (_) in
                self.deleteForMe(viewModels: viewModels)
            }))
            controller.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
            self.present(controller, animated: true, completion: nil)
        }
    }
    
    @IBAction func dismissAnnouncementBadgeAction(_ sender: Any) {
        if dataSource.category == .group {
            client.userDefaults.user.modify(.hasUnreadAnnouncement) { $0[conversationId] = nil }
        } else if let user = self.ownerUser {
            client.userDefaults.user.modify(.closeScamAnnouncementDate) { $0[user.userId] = Date() }
        }
        updateAnnouncementBadge(announcement: nil)
    }
    
    @IBAction func groupCallIndicatorPanAction(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            recognizer.setTranslation(.zero, in: nil)
        case .changed:
            groupCallIndicatorCenterYConstraint?.constant += recognizer.translation(in: nil).y
            recognizer.setTranslation(.zero, in: nil)
        case .ended:
            layoutGroupCallIndicatorView()
            UIView.animate(withDuration: 0.3,
                           delay: 0,
                           options: .curveEaseOut,
                           animations: view.layoutIfNeeded,
                           completion: nil)
        default:
            break
        }
    }
    
    @IBAction func joinGroupCallAction(_ sender: Any) {
        startOrJoinGroupCall()
    }
    
    @objc func resizeInputWrapperAction(_ recognizer: ResizeInputWrapperGestureRecognizer) {
        if #available(iOS 17, *), !conversationInputViewController.hasCustomInput {
            return
        }
        let location = recognizer.location(in: inputWrapperView)
        let verticalVelocity = recognizer.velocity(in: view).y
        let regularInputWrapperHeight = conversationInputViewController.regularHeight
        var inputWrapperHeight: CGFloat {
            get {
                return inputWrapperHeightConstraint.constant
            }
            set {
                conversationInputViewController.setPreferredContentHeight(newValue, animated: false)
            }
        }
        switch recognizer.state {
        case .began:
            recognizer.inputWrapperHeightWhenBegan = inputWrapperHeight
        case .changed:
            if !tableView.isScrollEnabled {
                // Prevent input wrapper get resized when fast reply gesture is working
                return
            }
            let shouldMoveDown = verticalVelocity > 0 && location.y > 0
            let canMoveUp = !conversationInputViewController.textView.isFirstResponder
                || inputWrapperHeight < conversationInputViewController.regularHeight
            let shouldMoveUp = canMoveUp
                && location.y < 0
                && verticalVelocity < 0
                && recognizer.hasMovedInputWrapperDuringChangedState
            if shouldMoveDown || shouldMoveUp {
                recognizer.hasMovedInputWrapperDuringChangedState = true
                var newHeight = inputWrapperHeight - recognizer.translation(in: view).y
                if newHeight < conversationInputViewController.minimizedHeight {
                    newHeight = conversationInputViewController.minimizedHeight
                    if shouldMoveDown && conversationInputViewController.view.backgroundColor == .clear {
                        if #unavailable(iOS 26) {
                            conversationInputViewController.view.backgroundColor = .background
                        }
                    }
                }
                if conversationInputViewController.isMaximizable {
                    newHeight = min(newHeight, maxInputWrapperHeight)
                } else {
                    newHeight = min(newHeight, regularInputWrapperHeight)
                }
                inputWrapperHeight = newHeight
                view.layoutIfNeeded()
            }
            recognizer.setTranslation(.zero, in: view)
        case .ended:
            let shouldResize = abs(inputWrapperHeight - recognizer.inputWrapperHeightWhenBegan) > 1
                && !conversationInputViewController.textView.isFirstResponder
            if shouldResize {
                if verticalVelocity >= 0 {
                    if inputWrapperHeight > regularInputWrapperHeight {
                        conversationInputViewController.setPreferredContentHeightAnimated(.regular)
                    } else {
                        conversationInputViewController.dismissCustomInput(minimize: true)
                    }
                } else {
                    if inputWrapperHeight > conversationInputViewController.regularHeight {
                        conversationInputViewController.setPreferredContentHeightAnimated(.maximized)
                    } else {
                        conversationInputViewController.setPreferredContentHeightAnimated(.regular)
                    }
                }
            }
        case .cancelled, .failed:
            if recognizer.hasMovedInputWrapperDuringChangedState {
                conversationInputViewController.setPreferredContentHeight(
                    recognizer.inputWrapperHeightWhenBegan,
                    animated: true,
                )
            }
        default:
            break
        }
    }
    
    @objc func blockAction(_ sender: Any) {
        guard let userId = ownerUser?.userId else {
            return
        }
        strangerHintView.blockButton.isBusy = true
        Task { [weak self, client] in
            defer {
                self?.strangerHintView.blockButton.isBusy = false
            }
            do {
                if let item = try await client.changeRelationship(id: userId, fullName: nil, action: .block) {
                    self?.apply(item)
                }
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    @objc func addContactAction(_ sender: Any) {
        guard let user = ownerUser else {
            return
        }
        strangerHintView.addContactButton.isBusy = true
        Task { [weak self, client] in
            defer {
                self?.strangerHintView.addContactButton.isBusy = false
            }
            do {
                if let item = try await client.changeRelationship(id: user.userId, fullName: user.fullName, action: .add) {
                    self?.apply(item)
                }
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    @objc func exitGroupAndReportInviterAction(_ sender: Any) {
        guard let inviterId = inviterID else {
            return
        }
        let conversationId = self.conversationId
        let alert = UIAlertController(title: R.string.localizable.exit_group_and_report_inviter(), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: R.string.localizable.confirm(), style: .destructive, handler: { _ in
            let hud = Hud()
            hud.show(style: .busy, text: "")
            Task { [client = self.client] in
                defer {
                    hud.scheduleAutoHidden()
                }
                do {
                    _ = try await client.changeRelationship(id: inviterId, fullName: nil, action: .report)
                    do {
                        try await client.http.exitConversation(id: conversationId)
                    } catch HTTPClient.HTTPClientError.response(let error) where error == .forbidden || error == .notFound {
                        // The server no longer grants this account access.
                    }
                    try await client.withMessaging { try await $0.exitGroup(conversationID: conversationId) }
                    self.dataSource.conversation.status = ConversationStatus.quit.rawValue
                    self.updateSubtitleAndInputBar()
                    self.tableView.tableFooterView = nil
                    hud.set(style: .notification, text: R.string.localizable.done())
                } catch {
                    hud.set(style: .error, text: error.localizedDescription)
                }
            }
        }))
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }
    
    @objc func greetAppAction(_ sender: Any) {
        tableView.tableFooterView = nil
        composer.sendMessage(
            type: .signalText,
            quote: nil,
            value: "Hi",
            silentNotification: false,
        )
    }
    
    @objc func tapAction(_ recognizer: UIGestureRecognizer) {
        if conversationInputViewController.audioViewController.hideLongPressHint() {
            return
        }
        let tappedIndexPath = tableView.indexPathForRow(at: recognizer.location(in: tableView))
        let tappedViewModel: MessageViewModel? = {
            if let indexPath = tappedIndexPath {
                return dataSource?.viewModel(for: indexPath)
            } else {
                return nil
            }
        }()
        if tableView.allowsMultipleSelection {
            if let indexPath = tappedIndexPath, let viewModel = tappedViewModel {
                if let indexPaths = tableView.indexPathsForSelectedRows, indexPaths.contains(indexPath) {
                    tableView.deselectRow(at: indexPath, animated: true)
                    dataSource.selectedViewModels[viewModel.message.messageId] = nil
                } else {
                    let availability = self.viewModel(viewModel, availabilityForMultipleSelectionWith: multipleSelectionActionView.intent)
                    switch availability {
                    case .available:
                        tableView.selectRow(at: indexPath, animated: true, scrollPosition: .none)
                        dataSource.selectedViewModels[viewModel.message.messageId] = viewModel
                    case let .visibleButUnavailable(reason):
                        presentGotItAlertController(title: reason)
                    case .invisible:
                        break
                    }
                }
            }
            multipleSelectionActionView.numberOfSelection = dataSource.selectedViewModels.count
            return
        }
        if let indexPath = tappedIndexPath, let cell = tableView.cellForRow(at: indexPath) as? MessageCell, cell.contentFrame.contains(recognizer.location(in: cell)), let viewModel = tappedViewModel {
            let message = viewModel.message
            let isImageOrVideo = message.category.hasSuffix("_IMAGE") || message.category.hasSuffix("_VIDEO")
            let mediaStatusIsReady = message.mediaStatus == MediaStatus.done.rawValue || message.mediaStatus == MediaStatus.read.rawValue
            if let quoteMessageId = viewModel.message.quoteMessageId, !quoteMessageId.isEmpty, let quote = cell.quotedMessageViewIfLoaded, quote.bounds.contains(recognizer.location(in: quote)) {
                if let indexPath = dataSource?.indexPath(where: { $0.messageId == quoteMessageId }) {
                    quotingMessageId = message.messageId
                    scheduleCellBackgroundFlash(messageId: quoteMessageId)
                    tableView.scrollToRow(at: indexPath, at: .middle, animated: true)
                } else {
                    Task { [weak self, client] in
                        guard let self, (try? await client.messages.messageExists(id: quoteMessageId)) == true else {
                            return
                        }
                        self.quotingMessageId = message.messageId
                        self.messageIdToFlashAfterAnimationFinished = quoteMessageId
                        self.reloadWithMessageId(quoteMessageId, scrollUpwards: false)
                    }
                }
            } else if message.isAudioReadyForPlayback {
                if session.audioMessagePlayer.playingMessage?.messageId == message.messageId, session.audioMessagePlayer.player?.status == .playing {
                    session.audioMessagePlayer.pause()
                } else if session.calls.hasCall {
                    alert(R.string.localizable.call_on_another_call_hint())
                } else {
                    (cell as? AudioMessageCell)?.updateUnreadStyle()
                    session.audioMessagePlayer.play(message: message)
                }
            } else if (isImageOrVideo && mediaStatusIsReady) || message.category.hasSuffix("_LIVE"), let item = GalleryItem(transcriptId: nil, message: message, attachments: dataSource.client.attachments), let cell = cell as? PhotoRepresentableMessageCell {
                adjustTableViewContentOffsetWhenInputWrapperHeightChanges = false
                conversationInputViewController.dismiss()
                adjustTableViewContentOffsetWhenInputWrapperHeightChanges = true
                if let sceneDelegate = cell.window?.windowScene?.delegate as? SceneDelegate,
                   let galleryViewController = sceneDelegate.prepareGalleryWindow(session: session)?.galleryViewController,
                   !galleryViewController.isPresented
                {
                    galleryViewController.source = self
                    galleryViewController.conversationId = conversationId
                    galleryViewController.show(item: item, from: cell)
                }
            } else if message.category.hasSuffix("_DATA"), let viewModel = viewModel as? DataMessageViewModel, let cell = cell as? DataMessageCell {
                if viewModel.mediaStatus == MediaStatus.done.rawValue || viewModel.mediaStatus == MediaStatus.read.rawValue {
                    conversationInputViewController.dismiss()
                    let sceneDelegate = view.window?.windowScene?.delegate as? SceneDelegate
                    sceneDelegate?.galleryWindow?.galleryViewController.pipController?.pauseAction(self)
                    if viewModel.isListPlayable {
                        if session.calls.hasCall {
                            alert(R.string.localizable.call_on_another_call_hint())
                        } else {
                            let item = PlaylistItem(message: message, attachments: client.attachments)
                            PlaylistManager.shared.playOrPause(index: 0, in: [item], source: .conversation(message.conversationId))
                        }
                    } else {
                        openDocumentAction(message: message)
                    }
                } else {
                    cell.toggleAttachmentTransfer()
                }
            } else if message.category.hasSuffix("_CONTACT"), let shareUserId = message.sharedUserId {
                conversationInputViewController.dismiss()
                showUser(id: shareUserId)
            } else if message.category.hasSuffix("_POST") {
                let message = Message(item: message)
                let post = PostWebViewController(session: session, message: message)
                navigationController?.pushViewController(post, animated: true)
            } else if viewModel is ExpirationDurationMessageViewModel {
                conversationInputViewController.dismiss()
                if dataSource.canEditExpiration {
                    let controller = MessageExpirationDurationViewController(client: client, conversation: dataSource.conversation)
                    navigationController?.pushViewController(controller, animated: true)
                } else {
                    open(url: .disappearingMessage)
                }
            } else if message.category == MessageCategory.extEncryption.rawValue {
                conversationInputViewController.dismiss()
                UserOperationAnalytics.tradeSource = .url
                open(url: .aboutEncryption)
            } else if message.category == MessageCategory.systemAccountSnapshot.rawValue,
                      let assetID = message.snapshotAssetId,
                      let snapshotID = message.snapshotId,
                      let session = self.session
            {
                conversationInputViewController.dismiss()
                Task { @MainActor [weak self] in
                    guard let asset = try? await session.client.legacyAssetItem(id: assetID),
                          let snapshot = try? await session.client.legacySnapshotItem(id: snapshotID)
                    else {
                        return
                    }
                    let viewController = LegacyTransactionViewController.instance(
                        session: session,
                        asset: asset,
                        snapshot: snapshot,
                    )
                    self?.navigationController?.pushViewController(viewController, animated: true)
                }
            } else if message.category == MessageCategory.systemSafeSnapshot.rawValue
                        || message.category == MessageCategory.systemSafeInscription.rawValue,
                      let snapshotID = message.snapshotId,
                      let session = self.session
            {
                Task { @MainActor [weak self] in
                    guard let self else {
                        return
                    }
                    do {
                        guard let snapshot = try await session.client.userStore({ try await $0.snapshotItem(id: snapshotID) }),
                              let token = try await session.client.tokenItem(assetID: snapshot.snapshot.assetID)
                        else {
                            return
                        }
                        let viewController = try await SafeSnapshotViewController(
                            session: session,
                            token: token,
                            snapshot: snapshot,
                        )
                        self.navigationController?.pushViewController(viewController, animated: true)
                    } catch {
                        session.client.logs.reportWalletError(error, category: "ConversationViewController")
                    }
                }
            } else if message.category == MessageCategory.appCard.rawValue, let appCard = message.appCard {
                conversationInputViewController.dismiss()
                openAppCard(appCard: appCard, sendUserId: message.userId)
            } else if message.category.hasSuffix("_LOCATION"), let location = message.location {
                let vc = LocationPreviewViewController(location: location)
                navigationController?.pushViewController(vc, animated: true)
            } else if message.category.hasSuffix("_TRANSCRIPT") {
                let vc = TranscriptPreviewViewController(session: session, transcriptMessage: message)
                view.window?.endEditing(true)
                present(vc, animated: true, completion: nil)
            } else if message.category.hasSuffix("_STICKER") {
                conversationInputViewController.dismiss()
                let vc = StickerPreviewViewController(stickerStore: session.stickers, message: message)
                vc.presentAsChild(of: self)
            } else {
                conversationInputViewController.dismiss()
            }
        } else {
            conversationInputViewController.dismiss()
        }
    }
    
    @objc func fastReplyAction(_ recognizer: FastReplyGestureRecognizer) {
        switch recognizer.state {
        case .began:
            let location = recognizer.location(in: tableView)
            if let indexPath = tableView.indexPathForRow(at: location) {
                recognizer.cell = tableView.cellForRow(at: indexPath) as? MessageCell
            }
            recognizer.setTranslation(.zero, in: recognizer.view)
            tableView.isScrollEnabled = false
            feedback.prepare()
        case .changed:
            guard let cell = recognizer.cell else {
                return
            }
            let oldX = cell.messageContentView.frame.origin.x
            var newX = oldX + recognizer.translation(in: recognizer.view).x
            newX = min(0, max(-fastReplyMaxDistance, newX))
            if oldX > -fastReplyConfirmedDistance && newX <= -fastReplyConfirmedDistance {
                feedback.impactOccurred()
            }
            cell.messageContentView.frame.origin.x = newX
            recognizer.setTranslation(.zero, in: recognizer.view)
        case .ended:
            tableView.isScrollEnabled = true
            guard let cell = recognizer.cell else {
                return
            }
            let shouldQuote = cell.messageContentView.frame.origin.x <= -fastReplyConfirmedDistance
            UIView.animate(withDuration: animationDuration) {
                cell.messageContentView.frame.origin.x = 0
            }
            if shouldQuote, let viewModel = cell.viewModel {
                conversationInputViewController.quote = (viewModel.message, viewModel.thumbnail)
            }
        case .cancelled, .failed:
            tableView.isScrollEnabled = true
        default:
            break
        }
    }
    
    @objc func presentTextPreviewAction(_ recognizer: UITapGestureRecognizer) {
        guard let cell = tableView.messageCellForRow(at: recognizer.location(in: tableView)) else {
            return
        }
        guard type(of: cell) == TextMessageCell.self else {
            return
        }
        guard let viewModel = cell.viewModel as? TextMessageViewModel else {
            return
        }
        guard cell.contentFrame.contains(recognizer.location(in: cell)) else {
            return
        }
        guard !(tableView.isDragging && tableView.isDecelerating) else {
            return
        }
        guard presentedViewController == nil, transitionCoordinator == nil else {
            return
        }
        let preview = TextPreviewViewController(
            client: client,
            text: .attributed(viewModel.contentAttributedString),
        )
        preview.delegate = self
        present(preview, animated: true)
    }
    
    @objc func showReportMenuAction() {
        guard !self.conversationId.isEmpty else {
            return
        }
        
        let conversationId = self.conversationId
        Task {
            let host = try? await client.http.currentHost
            let alc = UIAlertController(title: R.string.localizable.report_title(), message: host, preferredStyle: .actionSheet)
            alc.addAction(UIAlertAction(title: R.string.localizable.send_to_developer(), style: .default, handler: { (_) in
                self.report(conversationId: conversationId, message: nil)
            }))
            alc.addAction(UIAlertAction(title: R.string.localizable.share_log_file(), style: .default, handler: { (_) in
                self.reportAirDop(conversationId: conversationId)
            }))
            if !Self.allowReportSingleMessage {
                alc.addAction(UIAlertAction(title: R.string.localizable.allow_manual_report_message(), style: .default, handler: { (_) in
                    Self.allowReportSingleMessage = true
                }))
            }
            
            if client.identityNumber == "762532" || client.identityNumber == "26596" {
                if let userId = ownerUser?.userId, dataSource.category == .contact {
                    alc.addAction(UIAlertAction(title: R.string.localizable.copy_user_id(), style: .default, handler: {(_) in
                        UIPasteboard.general.string = userId
                    }))
                }
                alc.addAction(UIAlertAction(title: R.string.localizable.copy_conversation_id(), style: .default, handler: { (_) in
                    UIPasteboard.general.string = self.conversationId
                }))
            }
            
            alc.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
            self.present(alc, animated: true, completion: nil)
        }
    }
    
    // MARK: - Callbacks
    private func receive(_ event: MessagingEvent) {
        switch event {
        case let .conversationSynced(id) where id == conversationId:
            Task { [weak self, client] in
                if let conversation = try? await client.conversations.fetchItem(id: id) {
                    self?.apply(conversation)
                }
            }
        case let .conversationExpireInChanged(id, expireIn) where id == conversationId:
            dataSource.conversation.expireIn = expireIn
            dataSource.conversation.isExpirationResolved = true
            apply(dataSource.conversation)
        case let .conversationStatusChanged(id, .quit) where id == conversationId:
            updateInvitationHintView()
        case let .mentionsMarkedRead(ids):
            mentionScrollingDestinations.removeAll(where: ids.contains)
        case let .usersUpdated(ids):
            guard let id = ownerUser?.userId, ids.contains(id) else {
                return
            }
            Task { [weak self, client] in
                if let user = try? await client.users.fetchItem(id: id) {
                    self?.apply(user)
                }
            }
        case .connectionStateChanged(.connected):
            if dataSource.category == .group {
                session.calls.membersManager.loadMembers(forConversationWith: conversationId)
            }
        case let .groupParticipantsChanged(id) where id == conversationId:
            updateSubtitleAndInputBar()
            conversationInputViewController.loadBots(conversationID: id)
            Task { [weak self, client] in
                if let users = try? await client.participants.fetchUserItems(conversationID: id) {
                    self?.userHandleViewController.users = users
                }
            }
        case let .messageRecalled(id, conversation, _) where conversation == conversationId:
            if id == previewDocumentMessageId {
                previewDocumentController?.dismissPreview(animated: true)
                previewDocumentController?.dismissMenu(animated: true)
                previewDocumentController = nil
                previewDocumentMessageId = nil
            }
            pinnedMessageIds.remove(id)
            if pinnedMessageIds.isEmpty {
                pinMessageBannerViewIfLoaded?.isHidden = true
            } else if client.userDefaults.user[.pinMessageBanners][conversation] == nil {
                hidePinMessagePreview()
            }
            layoutGroupCallIndicatorView()
        case let .messagesPinned(id, ids, noticeID) where id == conversationId:
            pinnedMessageIds.formUnion(ids)
            Task { [weak self, client] in
                guard let item = try? await client.messages.fetchItem(id: noticeID),
                      let self, !pinnedMessageIds.isDisjoint(with: ids) else {
                    return
                }
                pinMessageBannerView.isHidden = false
                updatePinMessagePreview(item: item)
                layoutGroupCallIndicatorView()
            }
        case let .messagesUnpinned(id, ids) where id == conversationId:
            pinnedMessageIds.subtract(ids)
            if pinnedMessageIds.isEmpty {
                pinMessageBannerViewIfLoaded?.isHidden = true
            } else if client.userDefaults.user[.pinMessageBanners][id] == nil {
                hidePinMessagePreview()
            }
        case let .messagesExpired(id, ids) where id == conversationId,
             let .messagesDeleted(id, ids) where id == conversationId:
            pinnedMessageIds.subtract(ids)
            if pinnedMessageIds.isEmpty {
                pinMessageBannerViewIfLoaded?.isHidden = true
            } else if client.userDefaults.user[.pinMessageBanners][conversationId] == nil {
                hidePinMessagePreview()
            }
            for id in ids {
                if let index = dataSource.indexPath(where: { $0.messageId == id }) {
                    _ = dataSource.removeViewModel(at: index)
                }
            }
            tableView.reloadData()
        default:
            break
        }
    }
    
    private func apply(_ conversation: ConversationItem) {
        dataSource.update(conversation: conversation)
        composer.expireIn = conversation.expireIn
        updateDisappearingMessageIcon(expireIn: conversation.isExpirationResolved ? conversation.expireIn : nil)
        if dataSource.category == .group {
            if !conversation.name.isEmpty {
                titleLabel.text = conversation.name
                titleView?.invalidateIntrinsicContentSize()
                navigationController?.navigationBar.setNeedsLayout()
            }
            let unread = client.userDefaults.user[.hasUnreadAnnouncement][conversationId] ?? false
            let visible = ScreenHeight.current > .short || !isShowingKeyboard
            updateAnnouncementBadge(announcement: unread && visible ? conversation.announcement : nil)
        }
        hideLoading()
    }
    
    func apply(_ user: UserItem) {
        ownerUser = user
        composer.ownerUser = user
        dataSource.ownerUser = user
        updateNavigationBar()
        conversationInputViewController.inputBarView.isHidden = false
        conversationInputViewController.update(opponentUser: user)
        conversationInputViewController.detectsMentionToken = user.isBot
        updateStrangerActionView()
        hideLoading()
        showScamAnnouncementIfNeeded()
    }
    
    @objc func didAddMessageOutOfBounds(_ notification: Notification) {
        if let count = notification.userInfo?[ConversationDataSource.UserInfoKey.unreadMessageCount] as? Int {
            unreadBadgeValue += count
        }
        if let ids = notification.userInfo?[ConversationDataSource.UserInfoKey.mentionedMessageIds] as? [String] {
            let newIDs = ids.filter { !mentionScrollingDestinations.contains($0) }
            mentionScrollingDestinations.append(contentsOf: newIDs)
        }
    }
    
    @objc func audioMessagePlayingManagerWillPlayNextNode(_ notification: Notification) {
        guard !tableView.isTracking else {
            return
        }
        guard let conversationId = notification.userInfo?[AudioMessagePlayingManager.conversationIdUserInfoKey] as? String, conversationId == dataSource.conversationId else {
            return
        }
        guard let messageId = notification.userInfo?[AudioMessagePlayingManager.messageIdUserInfoKey] as? String else {
            return
        }
        if let indexPath = dataSource.indexPath(where: { $0.messageId == messageId }) {
            let cellFrame = tableView.convert(tableView.rectForRow(at: indexPath), to: view)
            let isCellInvisible = cellFrame.minY < view.safeAreaInsets.top
                || cellFrame.maxY > view.bounds.height - inputWrapperView.frame.height
            if isCellInvisible {
                tableView.scrollToRow(at: indexPath, at: .middle, animated: true)
            }
        } else {
            dataSource.scrollToBottomAndReload(initialMessageId: messageId, completion: nil)
        }
    }
    
    @objc func endMultipleSelection() {
        dataSource.selectedViewModels.removeAll()
        for cell in tableView.visibleCells.compactMap({ $0 as? MessageCell }) {
            cell.setMultipleSelecting(false, animated: true)
        }
        tableView.indexPathsForSelectedRows?.forEach({ (indexPath) in
            tableView.deselectRow(at: indexPath, animated: true)
        })
        tableView.allowsMultipleSelection = false
        updateInputLayoutMode()
        navigationItem.setHidesBackButton(false, animated: true)
        navigationItem.setLeftBarButton(nil, animated: true)
        
        showInputWrapperConstraint.priority = .defaultHigh
        hideInputWrapperConstraint.priority = .defaultLow
        UIView.animateKeyframes(withDuration: 0.4, delay: 0, options: [], animations: {
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 1) {
                self.layoutBottomBar(height: self.inputWrapperHeightConstraint.constant)
            }
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.5) {
                self.multipleSelectionActionView.frame.origin.y = self.view.bounds.height
            }
            UIView.addKeyframe(withRelativeStartTime: 0.5, relativeDuration: 0.5) {
                self.view.layoutIfNeeded()
            }
        }, completion: { _ in
            self.multipleSelectionActionView.removeFromSuperview()
        })
    }
    
    @objc func keyboardWillShow(_ notification: Notification) {
        isShowingKeyboard = true
        if ScreenHeight.current <= .short {
            updateAnnouncementBadge(announcement: nil)
        }
    }
    
    @objc func keyboardWillHide(_ notification: Notification) {
        isShowingKeyboard = false
        if dataSource.category == .group {
            let hasUnreadAnnouncement = self.client.userDefaults.user[.hasUnreadAnnouncement][conversationId] ?? false
            if ScreenHeight.current <= .short && hasUnreadAnnouncement {
                updateAnnouncementBadge(announcement: dataSource.conversation.announcement)
            }
        } else {
            if ScreenHeight.current <= .short {
                showScamAnnouncementIfNeeded()
            }
        }
    }
    
    @objc private func wallpaperDidChange(_ notification: Notification) {
        guard let conversationId = notification.userInfo?[Wallpaper.conversationIdUserInfoKey] as? String, conversationId == self.conversationId else {
            return
        }
        wallpaperImageView.wallpaper = Wallpaper.wallpaper(for: .conversation(conversationId), client: client)
    }
    
    func updateKeyboardDismissPadding(_ padding: CGFloat) {
        guard #available(iOS 17, *) else {
            return
        }
        let guide = view.keyboardLayoutGuide
        if guide.keyboardDismissPadding != padding {
            guide.keyboardDismissPadding = padding
        }
    }
    
    func updateInputLayoutMode() {
        guard !keyboardInputConstraints.isEmpty else {
            return
        }
        if conversationInputViewController.hasCustomInput || tableView.allowsMultipleSelection {
            NSLayoutConstraint.deactivate(keyboardInputConstraints)
            inputWrapperHeightConstraint.constant = max(
                conversationInputViewController.minimizedHeight,
                inputWrapperView.bounds.height,
            )
            inputWrapperHeightConstraint.priority = .almostRequired
        } else {
            inputWrapperHeightConstraint.priority = .almostInexist
            NSLayoutConstraint.activate(keyboardInputConstraints)
        }
        view.setNeedsLayout()
    }
    
    func updateInputWrapper(for preferredContentHeight: CGFloat, animated: Bool) {
        if followsKeyboard {
            if animated {
                UIView.animate(withDuration: animationDuration) { self.view.layoutIfNeeded() }
            } else {
                UIView.performWithoutAnimation { self.view.layoutIfNeeded() }
            }
            return
        }
        let newHeight = min(maxInputWrapperHeight, preferredContentHeight)
        inputWrapperHeightConstraint.constant = newHeight
        let layout = {
            self.layoutBottomBar(height: newHeight)
        }
        if animated {
            UIView.animate(
                withDuration: 0.5,
                delay: 0,
                options: .overdampedCurve,
                animations: layout,
            )
        } else {
            layout()
        }
    }
    
    func inputTextViewDidInputMentionCandidate(_ keyword: String?) {
        if let ownerUser = ownerUser, ownerUser.isBot {
            self.lastMentionCandidate = keyword
            let conversationId = conversationId
            Task { [weak self, client] in
                let since = Date().addingTimeInterval(-7 * TimeInterval.day).rfc3339String()
                guard let users = try? await client.users.fetchMentionCandidates(
                    conversationID: conversationId,
                    userID: client.userID,
                    keyword: keyword,
                    since: since,
                ) else {
                    return
                }
                DispatchQueue.main.async {
                    guard let self = self else {
                        return
                    }
                    guard keyword == self.lastMentionCandidate else {
                        return
                    }
                    self.userHandleViewController.users = users
                    self.userHandleViewController.reload(with: keyword) { (hasContent) in
                        self.isUserHandleHidden = !hasContent
                    }
                }
            }
        } else {
            userHandleViewController.reload(with: keyword) { (hasContent) in
                self.isUserHandleHidden = !hasContent
            }
        }
    }
    
    func inputUserHandle(with user: UserItem) {
        conversationInputViewController.textView.replaceInputingMentionToken(with: user)
    }
    
    func presentCamera() {
        VideoCaptureDevice.checkAuthorization {
            let picker = UIImagePickerController()
            picker.mediaTypes = [UTType.image.identifier]
            picker.delegate = self
            picker.modalPresentationStyle = .overFullScreen
            picker.sourceType = .camera
            self.present(picker, animated: true)
        } onDenied: { alert in
            self.present(alert, animated: true)
        }
    }
    
    func presentDocumentPicker() {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item, .content],
            asCopy: true
        )
        picker.delegate = self
        picker.modalPresentationStyle = .formSheet
        present(picker, animated: true, completion: nil)
    }
    
    func showTransfer() {
        guard let ownerUser else {
            return
        }
        EventReporting.report(event: .sendStart, tags: ["wallet": "main", "source": "chat"])
        let selector = MixinTokenSelectorViewController(session: session, intent: .send)
        selector.onSelected = { (token, location) in
            EventReporting.report(event: .sendTokenSelect, tags: ["method": location.asEventMethod])
            EventReporting.report(event: .sendRecipient, tags: ["type": "contact"])
            let inputAmount = TransferInputAmountViewController(
                session: self.session,
                tokenItem: token,
                receiver: .user(ownerUser)
            )
            self.navigationController?.pushViewController(inputAmount, animated: true)
        }
        present(selector, animated: true)
    }
    
    func showLocationPicker() {
        let vc = LocationPickerViewController(input: conversationInputViewController)
        navigationController?.pushViewController(vc, animated: true)
    }
    
    func showContactSelector() {
        let vc = ContactSelectorViewController.instance(session: session, conversationInputViewController: conversationInputViewController)
        navigationController?.pushViewController(vc, animated: true)
    }
    
    func callOwnerUserIfPresent() {
        guard let ownerUser = dataSource.ownerUser else {
            return
        }
        session.callPresenter.makePeerCall(with: ownerUser)
    }
    
    func openOpponentApp(_ app: App, verified: Bool) {
        guard !conversationId.isEmpty else {
            return
        }
        UIApplication.shared.homeNavigationController?.pushWebViewController(
            context: .init(conversationID: conversationId, app: app, isAppVerified: verified),
        )
    }
    
    func startOrJoinGroupCall() {
        guard dataSource.category == .group else {
            return
        }
        let presenter = session.callPresenter
        Task { @MainActor [weak self, client, presenter] in
            guard await client.connectionState == .connected, let self else {
                presenter.alert(error: CallError.networkFailure)
                return
            }
            let conversation = self.dataSource.conversation
            let conversationId = conversation.conversationId
            
            AVAudioSession.sharedInstance().requestRecordPermission { isGranted in
                DispatchQueue.main.async {
                    guard isGranted else {
                        presenter.alert(error: CallError.microphonePermissionDenied)
                        return
                    }
                    let activeCall = presenter.activeCall
                    if presenter.isInterfaceMinimized, activeCall?.conversationId == conversationId {
                        presenter.setInterfaceMinimized(false, animated: true, completion: nil)
                    } else if activeCall != nil {
                        presenter.alert(error: CallError.busy)
                    } else {
                        let inCallIDs = presenter.membersManager.memberIDs(forConversationWith: conversationId)
                        if !inCallIDs.isEmpty {
                            presenter.showJoinGroupCallConfirmation(conversation: conversation, memberIDs: inCallIDs)
                        } else {
                            let picker = GroupCallMemberPickerViewController(client: client, conversation: conversation)
                            picker.appearance = .startNewCall
                            picker.onConfirmation = { members in
                                presenter.makeGroupCall(conversation: conversation, invitees: members)
                            }
                            self.present(picker, animated: true, completion: nil)
                        }
                    }
                }
            }
        }
    }
    
    func scrollToMessage(messageId: String) {
        if let indexPath = dataSource.indexPath(where: { $0.messageId == messageId }) {
            scheduleCellBackgroundFlash(messageId: messageId)
            tableView.scrollToRow(at: indexPath, at: .middle, animated: true)
        } else {
            Task { [weak self, client] in
                guard let self, (try? await client.messages.messageExists(id: messageId)) == true else {
                    return
                }
                self.messageIdToFlashAfterAnimationFinished = messageId
                self.reloadWithMessageId(messageId, scrollUpwards: true)
            }
        }
    }
    
}


// MARK: - UIGestureRecognizerDelegate
extension ConversationViewController: UIGestureRecognizerDelegate {
    
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        switch gestureRecognizer {
        case resizeInputRecognizer:
            if #available(iOS 17, *), !conversationInputViewController.hasCustomInput {
                return false
            }
            return tableView.isScrollEnabled
                && inputWrapperHeightConstraint.constant > conversationInputViewController.minimizedHeight
        case fastReplyRecognizer:
            guard !tableView.allowsMultipleSelection else {
                return false
            }
            guard let indexPath = tableView.indexPathForRow(at: gestureRecognizer.location(in: tableView)) else {
                return false
            }
            guard let cell = tableView.cellForRow(at: indexPath) as? MessageCell else {
                return false
            }
            guard let viewModel = cell.viewModel, availableActions(for: viewModel.message).contains(.reply) else {
                return false
            }
            let velocity = fastReplyRecognizer.velocity(in: nil)
            return velocity.x < 0 && abs(velocity.x) > abs(velocity.y) * 2
        case textPreviewRecognizer:
            return !tableView.allowsMultipleSelection
        default:
            return true
        }
    }
    
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        switch gestureRecognizer {
        case tapRecognizer:
            if let view = touch.view as? CoreTextLabel {
                return !view.canResponseTouch(at: touch.location(in: view))
            } else {
                return true
            }
        default:
            return true
        }
    }
    
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return !(gestureRecognizer == tapRecognizer || otherGestureRecognizer == tapRecognizer)
    }
    
}

// MARK: - UITableViewDataSource
extension ConversationViewController: UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return dataSource?.viewModels(for: section)?.count ?? 0
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let viewModel = dataSource?.viewModel(for: indexPath) else {
            return self.tableView.dequeueReusableCell(withReuseId: .unknown, for: indexPath)
        }
        let cell = self.tableView.dequeueReusableCell(withMessage: viewModel.message, for: indexPath)
        if let cell = cell as? UnreadHintMessageCell {
            cell.label.font = viewModel.fonts.systemMessage
        }
        if let cell = cell as? DetailInfoMessageCell {
            cell.delegate = self
        }
        if let cell = cell as? TextMessageCell {
            cell.contentLabel.delegate = self
        }
        if let cell = cell as? PhotoMessageCell {
            cell.captionLabel.delegate = self
        }
        if let cell = cell as? AppButtonGroupMessageCell {
            cell.appButtonDelegate = self
        }
        if let cell = cell as? AudioMessageCell {
            cell.audioMessagePlayingManager = session.audioMessagePlayer
        }
        if let cell = cell as? MessageCell {
            CATransaction.performWithoutAnimation {
                cell.render(viewModel: viewModel)
                cell.layoutIfNeeded()
            }
        }
        if let cell = cell as? AppCardV1MessageCell {
            cell.appButtonDelegate = self
            cell.cardContentView.descriptionLabel?.delegate = self
        }
        return cell
    }
    
    func numberOfSections(in tableView: UITableView) -> Int {
        return dataSource?.dates.count ?? 0
    }
    
}

// MARK: - UIScrollViewDelegate
extension ConversationViewController: UIScrollViewDelegate {
    
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateAccessoryButtons(animated: !isAppearanceAnimating)
    }
    
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        didManuallyStoppedTableViewDecelerating = false
        UIView.animate(withDuration: animationDuration) {
            self.tableView.setFloatingHeaderViewsHidden(false, animated: false)
        }
    }
    
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            didManuallyStoppedTableViewDecelerating = true
            tableView.setFloatingHeaderViewsHidden(true, animated: true, delay: 0.5)
        }
    }
    
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if !tableView.isTracking && !didManuallyStoppedTableViewDecelerating {
            tableView.setFloatingHeaderViewsHidden(true, animated: true)
        }
    }
    
    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        // With this implementation tableView will scroll to {0, 0}, or it will scrolls all the way up to first message in this conversation
        if tableView.numberOfSections >= 1, tableView.numberOfRows(inSection: 0) >= 1 {
            tableView.scrollToRow(at: IndexPath(row: 0, section: 0), at: .top, animated: true)
        }
        return false
    }
    
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        DispatchQueue.main.async {
            self.tableView.setFloatingHeaderViewsHidden(true, animated: true, delay: 1)
        }
        if let id = self.messageIdToFlashAfterAnimationFinished, let indexPath = self.dataSource.indexPath(where: { $0.messageId == id }) {
            if self.flashCellBackground(at: indexPath) {
                self.messageIdToFlashAfterAnimationFinished = nil
            }
        }
    }
    
}

// MARK: - UITableViewDelegate
extension ConversationViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        if let cell = cell as? MessageCell, let viewModel = cell.viewModel {
            CATransaction.performWithoutAnimation {
                if tableView.allowsMultipleSelection {
                    let intent = multipleSelectionActionView.intent
                    let availability = self.viewModel(viewModel, availabilityForMultipleSelectionWith: intent)
                    switch availability {
                    case .available:
                        cell.setMultipleSelecting(true, animated: false)
                    case .visibleButUnavailable:
                        cell.setMultipleSelecting(true, animated: false)
                        cell.checkmarkView.status = .nonSelectable
                    case .invisible:
                        cell.setMultipleSelecting(false, animated: false)
                    }
                } else {
                    cell.setMultipleSelecting(false, animated: false)
                }
                cell.layoutIfNeeded()
            }
        }
        guard let dataSource = dataSource else {
            return
        }
        if !isAppearanceAnimating {
            // Keep focusIndexPath until viewDidAppear
            dataSource.focusIndexPath = indexPath
        }
        if indexPath.section == 0 && indexPath.row <= loadMoreMessageThreshold {
            dataSource.loadMoreAboveIfNeeded()
        }
        if let lastIndexPath = dataSource.lastIndexPath, indexPath.section == lastIndexPath.section, indexPath.row >= lastIndexPath.row - loadMoreMessageThreshold {
            dataSource.loadMoreBelowIfNeeded()
        }
        
        if let viewModel = dataSource.viewModel(for: indexPath) {
            let message = viewModel.message
            let messageId = message.messageId
            
            (cell as? AttachmentLoadingMessageCell)?.observeAttachment()
            if viewModel is InscriptionMessageViewModel, message.inscription == nil, let snapshotID = message.snapshotId {
                client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client] in
                    try await client.withMessaging { engine in
                        try await engine.refreshInscription(snapshotID: snapshotID, messageID: messageId)
                    }
                }
            }
            if messageId == dataSource.firstUnreadMessageId || cell is UnreadHintMessageCell {
                unreadBadgeValue = 0
                dataSource.firstUnreadMessageId = nil
            }
            if messageId == quotingMessageId {
                quotingMessageId = nil
            }
            if let hasMentionRead = message.hasMentionRead, !hasMentionRead {
                message.hasMentionRead = true
                mentionScrollingDestinations.removeAll(where: { $0 == message.messageId })
                let id = message.messageId
                client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client, conversationId] in
                    try await client.withMessaging { engine in
                        _ = try await engine.markMentionRead(conversationID: conversationId, messageID: id)
                    }
                }
            }
        }
    }
    
    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        (cell as? AttachmentLoadingMessageCell)?.transferObservation = nil
        if let cell = cell as? PhotoRepresentableMessageCell {
            cell.setGalleryContentHidden(false)
        }
        guard let viewModel = dataSource?.viewModel(for: indexPath) else {
            return
        }
        if viewModel.message.messageId == quotingMessageId, let lastVisibleIndexPath = tableView.indexPathsForVisibleRows?.last, lastVisibleIndexPath.section > indexPath.section || (lastVisibleIndexPath.section == indexPath.section && lastVisibleIndexPath.row > indexPath.row) {
            quotingMessageId = nil
        }
    }
    
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        guard let viewModel = dataSource?.viewModel(for: indexPath) else {
            return 44
        }
        if viewModel.cellHeight.isNaN || viewModel.cellHeight < 1 {
            return 44
        } else {
            return viewModel.cellHeight
        }
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        return ConversationDateHeaderView.height
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: ConversationTableView.ReuseId.header.rawValue) as! ConversationDateHeaderView
        header.label.font = session.messageFonts.current.systemMessage
        if let date = dataSource?.dates[section] {
            header.label.text = DateFormatter.yyyymmdd.date(from: date)?.chatTimeAgo()
        }
        return header
    }
    
    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        nil
    }
    
    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        if let label = tableView.hitTest(point, with: nil) as? CoreTextLabel, label.canResponseTouch(at: tableView.convert(point, to: label)) {
            return nil
        } else {
            return contextMenuConfigurationForRow(at: indexPath)
        }
    }
    
    func tableView(_ tableView: UITableView, previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        previewForContextMenu(with: configuration)
    }
    
    func tableView(_ tableView: UITableView, previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        previewForContextMenu(with: configuration)
    }
    
    func tableView(_ tableView: UITableView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?) {
        if let animator = animator {
            animator.addCompletion(dataSource.performPendingMessagePinningUpdate)
        } else {
            dataSource.performPendingMessagePinningUpdate()
        }
    }
    
}

// MARK: - DetailInfoMessageCellDelegate
extension ConversationViewController: DetailInfoMessageCellDelegate {
    
    func detailInfoMessageCellDidSelectFullname(_ cell: DetailInfoMessageCell) {
        guard
            let indexPath = tableView.indexPath(for: cell),
            let message = dataSource?.viewModel(for: indexPath)?.message
        else {
            return
        }
        showUser(id: message.userId)
    }
    
    private func showUser(id: String) {
        Task { [weak self, client] in
            guard let user = try? await client.users.fetchItem(id: id) else {
                return
            }
            let vc = UserProfileViewController(session: session, user: user)
            self?.present(vc, animated: true)
        }
    }
    
}

// MARK: - AppButtonDelegate
extension ConversationViewController: AppButtonDelegate {
    
    func appButtonCell(_ cell: MessageCell, didSelectActionAt index: Int) {
        guard
            let indexPath = tableView.indexPath(for: cell),
            let message = dataSource?.viewModel(for: indexPath)?.message
        else {
            return
        }
        if let appButtons = message.appButtons {
            if index < appButtons.count {
                UserOperationAnalytics.tradeSource = .url
                openAction(action: appButtons[index].action, sendUserId: message.userId)
            }
        } else if case let .v1(content) = message.appCard {
            if index < content.actions.count {
                UserOperationAnalytics.tradeSource = .appCard
                openAction(action: content.actions[index].action,
                           sendUserId: message.userId,
                           shareable: content.isShareable)
            }
        }
    }
    
    func contextMenuConfigurationForAppButtonGroupMessageCell(_ cell: MessageCell) -> UIContextMenuConfiguration? {
        guard let indexPath = tableView.indexPath(for: cell) else {
            return nil
        }
        return contextMenuConfigurationForRow(at: indexPath)
    }
    
    func previewForHighlightingContextMenuOfAppButtonGroupMessageCell(_ cell: MessageCell, with configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        previewForContextMenu(with: configuration)
    }
    
    func previewForDismissingContextMenuOfAppButtonGroupMessageCell(_ cell: MessageCell, with configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        previewForContextMenu(with: configuration)
    }
    
}

// MARK: - CoreTextLabelDelegate
extension ConversationViewController: UITextViewDelegate {
    
    // Works for UITextView in AnnouncementBadgeContentView
    func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
        if !openUrlOutsideApplication(URL) {
            UserOperationAnalytics.tradeSource = .url
            open(url: URL)
        }
        return false
    }
    
}

// MARK: - CoreTextLabelDelegate
extension ConversationViewController: CoreTextLabelDelegate {
    
    func coreTextLabel(_ label: CoreTextLabel, didSelectURL url: URL) {
        handleTapping(on: url)
        textPreviewRecognizer.isEnabled = false
        textPreviewRecognizer.isEnabled = true
    }
    
    func coreTextLabel(_ label: CoreTextLabel, didLongPressOnURL url: URL) {
        handleLongPressing(on: url)
    }
    
}

// MARK: - UIImagePickerControllerDelegate
extension ConversationViewController: UIImagePickerControllerDelegate {
    
    func imagePickerController(
        _ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]
    ) {
        picker.presentingViewController?.dismiss(animated: true) {
            guard let image = info[.originalImage] as? UIImage else {
                return
            }
            let preview = MediaPreviewViewController(resource: .image(image))
            preview.conversationInputViewController = self.conversationInputViewController
            self.present(preview, animated: true)
        }
    }
    
}

// MARK: - UINavigationControllerDelegate
extension ConversationViewController: UINavigationControllerDelegate {
    // Required by UIImagePickerController for no reason
}

// MARK: - UIDocumentPickerDelegate
extension ConversationViewController: UIDocumentPickerDelegate {
    
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard urls.count > 0 else {
            return
        }
        documentPicker(controller, didPickDocumentAt: urls[0])
    }
    
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentAt url: URL) {
        let vc = FileSendViewController.instance(documentUrl: url, conversationInputViewController: conversationInputViewController)
        navigationController?.pushViewController(vc, animated: true)
    }
    
}

// MARK: - UIDocumentInteractionControllerDelegate
extension ConversationViewController: UIDocumentInteractionControllerDelegate {
    
    func documentInteractionControllerViewControllerForPreview(_ controller: UIDocumentInteractionController) -> UIViewController {
        return self
    }
    
    func documentInteractionControllerDidEndPreview(_ controller: UIDocumentInteractionController) {
        previewDocumentController = nil
        previewDocumentMessageId = nil
    }
    
}

// MARK: - GalleryViewControllerDelegate
extension ConversationViewController: GalleryViewControllerDelegate {
    
    func galleryViewController(_ viewController: GalleryViewController, cellFor item: GalleryItem) -> GalleryTransitionSource? {
        guard viewIfLoaded?.window != nil else {
            return nil
        }
        return visiblePhotoRepresentableCell(of: item.messageId)
    }
    
    func galleryViewController(_ viewController: GalleryViewController, willShow item: GalleryItem) {
        guard viewController.pipController?.item != item else {
            return
        }
        setCell(ofMessageId: item.messageId, contentViewHidden: true)
    }
    
    func galleryViewController(_ viewController: GalleryViewController, didShow item: GalleryItem) {
        setCell(ofMessageId: item.messageId, contentViewHidden: false)
    }
    
    func galleryViewController(_ viewController: GalleryViewController, willDismiss item: GalleryItem) {
        setCell(ofMessageId: item.messageId, contentViewHidden: true)
    }
    
    func galleryViewController(_ viewController: GalleryViewController, didCancelDismissalFor item: GalleryItem) {
        setCell(ofMessageId: item.messageId, contentViewHidden: false)
    }
    
    func galleryViewController(_ viewController: GalleryViewController, didDismiss item: GalleryItem, relativeOffset: CGFloat?) {
        if let offset = relativeOffset, let indexPath = dataSource?.indexPath(where: { $0.messageId == item.messageId }), let cell = tableView.cellForRow(at: indexPath) as? PhotoRepresentableMessageCell {
            (dataSource.viewModel(for: indexPath) as? PhotoRepresentableMessageViewModel)?.layoutPosition = .relativeOffset(offset)
            cell.contentImageWrapperView.position = .relativeOffset(offset)
            cell.contentImageWrapperView.layoutIfNeeded()
        }
        setCell(ofMessageId: item.messageId, contentViewHidden: false)
    }
    
}

// MARK: - TextPreviewViewControllerDelegate
extension ConversationViewController: TextPreviewViewControllerDelegate {
    
    func textPreviewViewController(_ controller: TextPreviewViewController, didSelectURL url: URL) {
        handleTapping(on: url)
    }
    
    func textPreviewViewController(_ controller: TextPreviewViewController, didLongPressURL url: URL) {
        handleLongPressing(on: url)
    }
    
}

// MARK: - PinMessageBannerViewDelegate
extension ConversationViewController: PinMessageBannerViewDelegate {
    
    func pinMessageBannerViewDidTapPin(_ view: PinMessageBannerView) {
        let vc = PinMessagesPreviewViewController(session: session, conversationId: conversationId, isGroup: dataSource.category == .group)
        vc.delegate = self
        view.window?.endEditing(true)
        present(vc, animated: true, completion: nil)
    }
    
    func pinMessageBannerViewDidTapClose(_ view: PinMessageBannerView) {
        client.userDefaults.user.modify(.pinMessageBanners) { $0[conversationId] = nil }
        hidePinMessagePreview()
    }
    
    func pinMessageBannerViewDidTapPreview(_ view: PinMessageBannerView) {
        guard let id = client.userDefaults.user[.pinMessageBanners][conversationId] else {
            return
        }
        Task { [weak self, client] in
            let quoteID = try? await client.messages.fetchQuoteMessageID(messageID: id)
            if let quoteID {
                self?.scrollToMessage(messageId: quoteID)
            }
        }
    }
    
}

// MARK: - PinMessagesPreviewViewControllerDelegate
extension ConversationViewController: PinMessagesPreviewViewControllerDelegate {
    
    func pinMessagesPreviewViewController(_ controller: PinMessagesPreviewViewController, needsShowMessage messageId: String) {
        controller.dismiss(animated: true) {
            self.scrollToMessage(messageId: messageId)
        }
    }
    
}

// MARK: - Message Actions
extension ConversationViewController {
    
    private func availableActions(for message: MessageItem) -> [MessageAction] {
        let status = message.status
        let category = message.category
        let mediaStatus = message.mediaStatus
        
        var actions: [MessageAction]
        if status == MessageStatus.failed.rawValue || status == MessageStatus.unknown.rawValue || category.hasPrefix("WEBRTC_") {
            actions = [.delete]
        } else if category.hasSuffix("_TEXT") || category.hasSuffix("_POST") {
            actions = [.reply, .forward, .copy, .delete]
        } else if category.hasSuffix("_STICKER") {
            actions = [.addToStickers, .reply, .forward, .delete]
        } else if category.hasSuffix("_CONTACT") || category.hasSuffix("_LIVE") {
            actions = [.reply, .forward, .delete]
        } else if category.hasSuffix("_IMAGE") {
            let hasCaption = !(message.caption?.isEmpty ?? true)
            if mediaStatus == MediaStatus.done.rawValue || mediaStatus == MediaStatus.read.rawValue {
                actions = hasCaption ? [.addToStickers, .reply, .forward, .copy, .delete] : [.addToStickers, .reply, .forward, .delete]
            } else {
                actions = hasCaption ? [.reply, .copy, .delete] : [.reply, .delete]
            }
        } else if category.hasSuffix("_DATA") || category.hasSuffix("_VIDEO") || category.hasSuffix("_AUDIO") {
            if mediaStatus == MediaStatus.done.rawValue || mediaStatus == MediaStatus.read.rawValue {
                actions = [.reply, .forward, .delete]
            } else {
                actions = [.reply, .delete]
            }
        } else if category.hasSuffix("_LOCATION") {
            actions = [.forward, .reply, .delete]
        } else if category.hasSuffix("_TRANSCRIPT") {
            actions = [.reply, .delete]
            if message.mediaStatus == MediaStatus.done.rawValue {
                actions.insert(.forward, at: 0)
            }
        } else if ["SYSTEM_ACCOUNT_SNAPSHOT", "SYSTEM_SAFE_SNAPSHOT", "SYSTEM_SAFE_INSCRIPTION"].contains(category) {
            actions = [.delete]
        } else if category == MessageCategory.appCard.rawValue {
            actions = [.forward, .reply, .delete]
        } else if category == MessageCategory.appButtonGroup.rawValue {
            actions = [.delete]
        } else if category == MessageCategory.messageRecall.rawValue {
            actions = [.delete]
        } else {
            actions = []
        }
        if ConversationViewController.allowReportSingleMessage {
            actions.append(.report)
        }
        if canPinMessages, status != MessageStatus.sending.rawValue, status != MessageStatus.unknown.rawValue {
            let index: Int?
            if let replyIndex = actions.firstIndex(of: .reply) {
                index = replyIndex + 1
            } else if category == MessageCategory.appButtonGroup.rawValue {
                index = 0
            } else {
                index = nil
            }
            if let index = index {
                let action: MessageAction = pinnedMessageIds.contains(message.messageId) ? .unpin : .pin
                actions.insert(action, at: index)
            }
        }
        return actions
    }
    
    private func performActionOnSelectedRow(_ action: MessageAction) {
        guard let indexPath = tableView.indexPathForSelectedRow else {
            return
        }
        perform(action: action, onRowAt: indexPath)
    }
    
    private func perform(action: MessageAction, onRowAt indexPath: IndexPath) {
        guard let viewModel = dataSource?.viewModel(for: indexPath) else {
            return
        }
        let message = viewModel.message
        switch action {
        case .copy:
            if ["_TEXT", "_POST"].contains(where: message.category.hasSuffix(_:)) {
                UIPasteboard.general.string = message.content
            } else if message.category.hasSuffix("_IMAGE") {
                UIPasteboard.general.string = message.caption
            }
        case .delete:
            beginMultipleSelection(on: indexPath, intent: .delete)
        case .forward:
            beginMultipleSelection(on: indexPath, intent: .forward)
        case .reply:
            conversationInputViewController.quote = (message, viewModel.thumbnail)
        case .addToStickers:
            if message.category.hasSuffix("_STICKER"), let stickerId = message.stickerId {
                session.stickers.addFavorite(id: stickerId)
            } else {
                let vc = StickerAddViewController(stickerStore: session.stickers, source: .message(message))
                navigationController?.pushViewController(vc, animated: true)
            }
        case .report:
            report(conversationId: conversationId, message: message)
        case .pin, .unpin:
            dataSource.postponeMessagePinningUpdate(with: message.messageId)
            client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client, id = message.messageId, conversationId] in
                try await client.withMessaging { [pin = action == .pin] engine in
                    if pin {
                        try await engine.pinMessages(messageIDs: [id], conversationID: conversationId)
                    } else {
                        try await engine.unpinMessages(messageIDs: [id], conversationID: conversationId)
                    }
                }
            }
        }
    }
    
}

// MARK: - UI Related Helpers
extension ConversationViewController {
    
    private func updateNavigationBar() {
        let conversation = dataSource.conversation
        updateDisappearingMessageIcon(expireIn: conversation.isExpirationResolved ? conversation.expireIn : nil)
        let badgeImage: UIImage?
        if dataSource.category == .group {
            let conversation = dataSource.conversation
            titleLabel.text = conversation.name
            avatarImageView.setGroupImage(with: conversation.iconUrl)
            badgeImage = R.image.group_indicator_small()
            if let count = numberOfParticipants {
                subtitleLabel.text = R.string.localizable.participants_count("\(count)")
                subtitleLabel.alpha = 1
            } else {
                subtitleLabel.text = R.string.localizable.participants_count("")
                subtitleLabel.alpha = 0
            }
        } else if let user = ownerUser {
            subtitleLabel.text = user.identityNumber
            subtitleLabel.alpha = 1
            titleLabel.text = user.fullName
            avatarImageView.setImage(with: user)
            badgeImage = user.badge?.smallImage
        } else {
            subtitleLabel.text = nil
            subtitleLabel.alpha = 1
            badgeImage = nil
        }
        opponentUserBadgeView.image = badgeImage
        opponentUserBadgeView.isHidden = badgeImage == nil
    }
    
    private func updateDisappearingMessageIcon(expireIn: Int64?) {
        disappearingImageView.isHidden = (expireIn ?? 0) <= 0
        titleView?.invalidateIntrinsicContentSize()
        navigationController?.navigationBar.setNeedsLayout()
    }
    
    private func updateSubtitleAndInputBar() {
        let conversationId = dataSource.conversationId
        Task { [weak self, client] in
            guard let members = try? await client.participants.fetch(conversationID: conversationId), let self else {
                return
            }
            let count = members.count
            let isParticipant = members.contains { $0.userID == client.userID }
            canPinMessages = members.contains { $0.userID == client.userID && ["ADMIN", "OWNER"].contains($0.role) }
            let countChanged = self.numberOfParticipants != count
            self.numberOfParticipants = count
            self.isMember = isParticipant
            self.conversationInputViewController.deleteConversationButton.isHidden = isParticipant
            self.conversationInputViewController.inputBarView.isHidden = false
            if countChanged || self.subtitleLabel.alpha == 0 {
                self.subtitleLabel.text = R.string.localizable.participants_count("\(count)")
                self.subtitleLabel.alpha = 1
                self.titleView?.invalidateIntrinsicContentSize()
                self.navigationController?.navigationBar.setNeedsLayout()
            }
        }
    }
    
    private func updateAccessoryButtons(animated: Bool) {
        let position = tableView.contentSize.height - tableView.contentOffset.y - tableView.bounds.height
        let didReachThreshold = position > showScrollToBottomButtonThreshold
        let shouldShowScrollToBottomButton = didReachThreshold || !dataSource.didLoadLatestMessage
        if scrollToBottomWrapperView.alpha < 0.1 && shouldShowScrollToBottomButton {
            scrollToBottomWrapperHeightConstraint.constant = 48
            if animated {
                UIView.animate(withDuration: animationDuration) {
                    self.scrollToBottomWrapperView.alpha = 1
                    self.view.layoutIfNeeded()
                }
            } else {
                scrollToBottomWrapperView.alpha = 1
            }
        } else if scrollToBottomWrapperView.alpha > 0.9 && !shouldShowScrollToBottomButton {
            scrollToBottomWrapperHeightConstraint.constant = 5
            if animated {
                UIView.animate(withDuration: animationDuration) {
                    self.scrollToBottomWrapperView.alpha = 0
                    self.view.layoutIfNeeded()
                }
            } else {
                scrollToBottomWrapperView.alpha = 0
            }
            unreadBadgeValue = 0
            dataSource?.firstUnreadMessageId = nil
        }
    }
    
    private func updateStrangerActionView() {
        guard dataSource.category == .contact else {
            return
        }
        let conversationId = self.conversationId
        Task { [weak self, client] in
            let sent = try? await client.messages.hasSentMessage(conversationID: conversationId, userID: client.userID)
            guard let self else {
                return
            }
            if let ownerUser, ownerUser.relationship == "STRANGER", sent == false {
                tableView.tableFooterView = ownerUser.isBot ? appReceptionView : strangerHintView
            } else {
                tableView.tableFooterView = nil
            }
        }
    }
    
    private func updateInvitationHintView() {
        guard dataSource.category == .group else {
            return
        }
        Task { [weak self, client, conversationId] in
            let userID = client.userID
            let inviter = try? await client.readChat { db -> String? in
                guard let id = try db.inviterID(conversationID: conversationId, userID: userID),
                      try !db.hasSentMessage(conversationID: conversationId, userID: userID),
                      let user = try db.user(UserItem.self, id: id),
                      user.relationship != "FRIEND" else {
                    return nil
                }
                return id
            }
            guard let self else {
                return
            }
            inviterID = inviter
            tableView.tableFooterView = isMember && inviter != nil ? invitationHintView : nil
        }
    }
    
    private func updateNavigationBarHeightAndTableViewTopInset() {
        tableView.contentInset.top = view.safeAreaInsets.top
        tableView.verticalScrollIndicatorInsets.top = tableView.contentInset.top
    }
    
    // Returns true if the animation succeeds to perform, or false if cell not found
    @discardableResult
    private func flashCellBackground(at indexPath: IndexPath) -> Bool {
        guard let cell = self.tableView.cellForRow(at: indexPath) as? DetailInfoMessageCell else {
            return false
        }
        cell.updateAppearance(highlight: true, animated: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: {
            cell.updateAppearance(highlight: false, animated: true)
        })
        return true
    }
    
    private func scheduleCellBackgroundFlash(messageId: String) {
        let visibleIndexPath = tableView.indexPathsForVisibleRows?.first(where: { (indexPath) -> Bool in
            guard let viewModel = dataSource.viewModel(for: indexPath) else {
                return false
            }
            return viewModel.message.messageId == messageId
        })
        if let indexPath = visibleIndexPath {
            _ = flashCellBackground(at: indexPath)
        } else {
            messageIdToFlashAfterAnimationFinished = messageId
        }
    }
    
    private func setCell(ofMessageId id: String?, contentViewHidden hidden: Bool) {
        guard let id = id, let cell = visiblePhotoRepresentableCell(of: id) else {
            return
        }
        cell.setGalleryContentHidden(hidden)
    }
    
    private func frameOfPhotoRepresentableCell(_ cell: PhotoRepresentableMessageCell) -> CGRect {
        var rect = cell.contentImageView.convert(cell.contentImageView.bounds, to: view)
        if let scene = view.window?.windowScene,
           let statusBarFrame = scene.statusBarManager?.statusBarFrame,
           statusBarFrame.height == StatusBarHeight.inCall
        {
            rect.origin.y += (StatusBarHeight.inCall - StatusBarHeight.normal)
        }
        return rect
    }
    
    private func visiblePhotoRepresentableCell(of messageId: String) -> PhotoRepresentableMessageCell? {
        for case let cell as PhotoRepresentableMessageCell in tableView.visibleCells {
            if cell.viewModel?.message.messageId == messageId {
                return cell
            }
        }
        return nil
    }
    
    private func loadUserHandleAsChildIfNeeded() {
        guard userHandleViewController.parent == nil else {
            return
        }
        addChild(userHandleViewController)
        view.insertSubview(userHandleViewController.view, belowSubview: inputWrapperView)
        userHandleViewController.view.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.bottom.equalTo(inputWrapperView.snp.top)
        }
        userHandleViewController.didMove(toParent: self)
    }
    
    private func beginMultipleSelection(on indexPath: IndexPath, intent: MultipleSelectionIntent) {
        conversationInputViewController.textView.resignFirstResponder()
        conversationInputViewController.audioViewController.cancelIfRecording()
        navigationItem.setHidesBackButton(true, animated: true)
        let cancelItem = UIBarButtonItem(
            title: R.string.localizable.cancel(),
            style: .plain,
            target: self,
            action: #selector(endMultipleSelection),
        )
        navigationItem.setLeftBarButton(cancelItem, animated: true)
        tableView.allowsMultipleSelection = true
        updateInputLayoutMode()
        for cell in tableView.visibleCells {
            guard let cell = cell as? MessageCell, let viewModel = cell.viewModel else {
                continue
            }
            let availability = self.viewModel(viewModel, availabilityForMultipleSelectionWith: intent)
            switch availability {
            case .available:
                cell.setMultipleSelecting(true, animated: true)
            case .visibleButUnavailable:
                cell.setMultipleSelecting(true, animated: true)
                cell.checkmarkView.status = .nonSelectable
            case .invisible:
                cell.setMultipleSelecting(false, animated: true)
            }
        }
        multipleSelectionActionView.intent = intent
        multipleSelectionActionView.frame = CGRect(x: 0, y: view.bounds.height, width: view.bounds.width, height: multipleSelectionActionView.preferredHeight)
        multipleSelectionActionView.autoresizingMask = [.flexibleWidth]
        view.addSubview(multipleSelectionActionView)
        
        showInputWrapperConstraint.priority = .defaultLow
        hideInputWrapperConstraint.priority = .defaultHigh
        UIView.animateKeyframes(withDuration: 0.4, delay: 0, options: [], animations: {
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.5) {
                self.view.layoutIfNeeded()
            }
            UIView.addKeyframe(withRelativeStartTime: 0.5, relativeDuration: 0.5) {
                let y = self.view.bounds.height - self.multipleSelectionActionView.preferredHeight
                self.multipleSelectionActionView.frame.origin.y = y
            }
            UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 1) {
                self.layoutBottomBar(height: self.multipleSelectionActionView.preferredHeight)
            }
        }, completion: nil)
        DispatchQueue.main.async {
            guard let viewModel = self.dataSource.viewModel(for: indexPath) else {
                return
            }
            let availability = self.viewModel(viewModel, availabilityForMultipleSelectionWith: intent)
            switch availability {
            case .available:
                self.multipleSelectionActionView.numberOfSelection = 1
                self.tableView.selectRow(at: indexPath, animated: true, scrollPosition: .none)
                self.dataSource.selectedViewModels[viewModel.message.messageId] = viewModel
            case let .visibleButUnavailable(reason):
                self.multipleSelectionActionView.numberOfSelection = 0
                self.presentGotItAlertController(title: reason)
            case .invisible:
                break
            }
        }
    }
    
    private func layoutBottomBar(height: CGFloat) {
        updateTableViewBottomInset(bottomBarHeight: height)
        if view.window != nil {
            view.layoutIfNeeded()
        }
    }
    
    private func updateTableViewBottomInset(bottomBarHeight: CGFloat) {
        let bottomInset = bottomBarHeight + lastMessageBottomMarginHeight
        let contentOffset = tableView.contentOffset
        let panState = tableView.panGestureRecognizer.state
        // Capture this before changing the inset: UIKit may change its scrolling state
        // when the keyboard takes over the drag, or clamp an overscrolled offset.
        let preservesContentOffset = tableView.isTracking
            || tableView.isDragging
            || tableView.isDecelerating
            || panState == .began
            || panState == .changed
            || contentOffset.y < -tableView.adjustedContentInset.top
        var newContentOffsetY = contentOffset.y + bottomInset - tableView.contentInset.bottom
        if isAppearanceAnimating, let focusIndexPath = dataSource?.focusIndexPath {
            let focusRectY = tableView.rectForRow(at: focusIndexPath).origin.y
            let availableSpace = focusRectY
                - tableView.contentOffset.y
                - tableView.contentInset.top
                - ConversationDateHeaderView.height
            if availableSpace > 0 {
                newContentOffsetY = min(newContentOffsetY, tableView.contentOffset.y + availableSpace)
            } else {
                newContentOffsetY = tableView.contentOffset.y
            }
        }
        tableView.verticalScrollIndicatorInsets.bottom = bottomBarHeight - view.safeAreaInsets.bottom
        tableView.contentInset.bottom = bottomInset
        if preservesContentOffset {
            // Preserve rubber-banding as well as ordinary scrolling. The safe setter
            // would clamp the offset and snap an overscrolled table back to its top.
            if tableView.contentOffset != contentOffset {
                tableView.contentOffset = contentOffset
            }
        } else if adjustTableViewContentOffsetWhenInputWrapperHeightChanges {
            tableView.setContentOffsetYSafely(newContentOffsetY)
        }
    }
    
    // Announcement badge will be hidden if announcement passed in is nil or empty
    private func updateAnnouncementBadge(announcement: String?) {
        if let announcement = announcement, !announcement.isEmpty {
            if announcementBadgeContentView.superview == nil {
                announcementBadgeView.addSubview(announcementBadgeContentView)
                announcementBadgeContentView.snp.makeEdgesEqualToSuperview()
                announcementBadgeContentView.textView.delegate = self
            }
            announcementBadgeContentView.textView.text = announcement
            announcementBadgeContentView.layoutAsCompressed()
        } else {
            for subview in announcementBadgeView.subviews {
                subview.removeFromSuperview()
            }
        }
    }
    
    private func showScamAnnouncementIfNeeded() {
        guard let user = self.ownerUser else {
            return
        }
        guard user.isScam else {
            updateAnnouncementBadge(announcement: nil)
            return
        }
        let shouldShowAnnouncement: Bool
        if let date = self.client.userDefaults.user[.closeScamAnnouncementDate][user.userId] {
            shouldShowAnnouncement = abs(date.timeIntervalSinceNow) > .day
        } else {
            shouldShowAnnouncement = true
        }
        if shouldShowAnnouncement {
            announcementBadgeContentView.iconView.image = R.image.ic_warning()?.withRenderingMode(.alwaysOriginal)
            updateAnnouncementBadge(announcement: R.string.localizable.scam_warning())
        } else {
            updateAnnouncementBadge(announcement: nil)
        }
    }
    
    @objc private func groupCallMembersDidChange(_ notification: Notification) {
        guard let cid = notification.userInfo?[GroupCallMembersManager.UserInfoKey.conversationID] as? String,
              cid == conversationId
        else {
            return
        }
        updateGroupCallIndicatorViewHidden()
    }
    
    @objc private func updateGroupCallIndicatorViewHidden() {
        let memberIDs = session.calls.membersManager.memberIDs(forConversationWith: conversationId)
        if memberIDs.isEmpty || session.callPresenter.activeCall?.conversationId == conversationId {
            groupCallIndicatorViewIfLoaded?.isHidden = true
        } else {
            groupCallIndicatorView.isHidden = false
        }
    }
    
    private func layoutGroupCallIndicatorView() {
        guard let constraint = groupCallIndicatorCenterYConstraint else {
            return
        }
        let (minY, maxY) = groupCallIndicatorCenterYLimitation
        let y = max(minY, min(maxY, constraint.constant))
        constraint.constant = y
    }
    
    private func updatePinMessagePreview(item: MessageItem) {
        let preview = TransferPinAction.pinMessage(item: item, currentUserID: client.userID).replacingOccurrences(of: "\n\n", with: "\n")
        pinMessageBannerView.update(preview: preview)
        pinMessageBannerView.snp.updateConstraints { make in
            make.left.equalTo(0)
        }
    }
    
    private func hidePinMessagePreview() {
        guard let pinMessageBannerView = pinMessageBannerViewIfLoaded else {
            return
        }
        pinMessageBannerView.hideMessagePreview()
        pinMessageBannerView.snp.updateConstraints { make in
            make.left.equalTo(view.bounds.width - 60)
        }
    }
    
}

// MARK: - Helpers
extension ConversationViewController {
    
    private func finishInitialLoading() {
        resizeInputRecognizer = ResizeInputWrapperGestureRecognizer(target: self, action: #selector(resizeInputWrapperAction(_:)))
        if let popRecognizer = navigationController?.interactivePopGestureRecognizer {
            resizeInputRecognizer.require(toFail: popRecognizer)
        }
        resizeInputRecognizer.delegate = self
        tableView.addGestureRecognizer(resizeInputRecognizer)
        
        updateAccessoryButtons(animated: false)
        conversationInputViewController.finishLoading()
        let isGroup = dataSource.category == .group
        if isGroup {
            updateInvitationHintView()
        }
        hideLoading()
        let conversationId = self.conversationId
        Task { [weak self, client] in
            let bannerID = client.userDefaults.user[.pinMessageBanners][conversationId]
            guard let result = try? await client.readChat({ db in
                try (
                    db.participants(UserItem.self, conversationID: conversationId),
                    db.unreadMentions(conversationID: conversationId),
                    db.pinned(MessageItem.self, conversationID: conversationId),
                    bannerID.flatMap { try db.message(MessageItem.self, id: $0) },
                )
            }), let self else {
                return
            }
            let (users, mentions, pinned, visiblePinMessage) = result
            var ids = mentions
            let pinnedMessageIds = Set(pinned.map(\.messageId))
            let hasPinMessage = !pinned.isEmpty
            if !isGroup {
                canPinMessages = true
            }
            self.pinnedMessageIds = pinnedMessageIds
            UIView.performWithoutAnimation {
                self.userHandleViewController.users = users
                if isGroup {
                    let keyword = self.conversationInputViewController.textView.inputingMentionToken
                    self.userHandleViewController.reload(with: keyword) { (hasContent) in
                        self.isUserHandleHidden = !hasContent
                    }
                }
                ids.removeAll(where: self.dataSource.visibleMessageIds.contains)
                self.mentionScrollingDestinations = ids
                if hasPinMessage {
                    self.pinMessageBannerView.isHidden = false
                    if let item = visiblePinMessage {
                        self.updatePinMessagePreview(item: item)
                    } else {
                        self.hidePinMessagePreview()
                    }
                    self.layoutGroupCallIndicatorView()
                }
            }
        }
    }
    
    private func openDocumentAction(message: MessageItem) {
        guard let mediaUrl = message.mediaUrl else {
            return
        }
        guard let url = client.attachments.fileURL(for: .files, filename: mediaUrl) else {
            return
        }
        guard FileManager.default.fileExists(atPath: url.path)  else {
            return
        }
        previewDocumentController = UIDocumentInteractionController(url: url)
        previewDocumentController?.delegate = self
        if !(previewDocumentController?.presentPreview(animated: true) ?? false) {
            previewDocumentController?.presentOpenInMenu(from: CGRect.zero, in: self.view, animated: true)
        }
        previewDocumentMessageId = message.messageId
    }
    
    private func showLoading() {
        loadingView.startAnimating()
        titleStackView.isHidden = true
    }
    
    private func hideLoading() {
        loadingView.stopAnimating()
        titleStackView.isHidden = false
        titleView?.invalidateIntrinsicContentSize()
        navigationController?.navigationBar.setNeedsLayout()
    }
    
    private func openAppCard(appCard: AppCardData, sendUserId: String) {
        guard case let .v0(appCard) = appCard else {
            return
        }
        let action = appCard.action.absoluteString
        let isShareable = appCard.isShareable
        if let appId = appCard.appId, !appId.isEmpty {
            Task { [weak self, client] in
                let (app, verified) = await client.appEnvironment(userID: appId)
                DispatchQueue.main.async {
                    UserOperationAnalytics.tradeSource = .appCard
                    if let app {
                        self?.open(
                            url: appCard.action,
                            appEnvironment: (app, verified),
                            shareable: isShareable
                        )
                    } else {
                        self?.open(url: appCard.action, shareable: isShareable)
                    }
                }
            }
        } else {
            UserOperationAnalytics.tradeSource = .appCard
            openAction(action: action, sendUserId: sendUserId, shareable: isShareable)
        }
    }
    
    private func openAction(action: String, sendUserId: String, shareable: Bool? = nil) {
        guard !openInputAction(action: action) else {
            return
        }
        guard let url = URL(string: action) else {
            return
        }
        if let app = composer.opponentApp, app.appId == sendUserId {
            let verified = ownerUser?.isVerified ?? false
            open(url: url, appEnvironment: (app, verified), shareable: shareable)
        } else {
            Task { [weak self, client] in
                let (app, verified) = await client.appEnvironment(userID: sendUserId)
                DispatchQueue.main.async {
                    if let app {
                        self?.open(url: url, appEnvironment: (app, verified), shareable: shareable)
                    } else {
                        self?.open(url: url, shareable: shareable)
                    }
                }
            }
        }
    }
    
    private func openInputAction(action: String) -> Bool {
        guard action.hasPrefix("input:"), action.count > 6 else {
            return false
        }
        let inputAction = String(action.suffix(action.count - 6))
        if !inputAction.isEmpty {
            composer.sendMessage(
                type: .signalText,
                quote: nil,
                value: inputAction,
                silentNotification: false,
            )
        }
        return true
    }
    
    private func open(
        url: URL,
        appEnvironment: (app: App, isVerified: Bool)? = nil,
        shareable: Bool? = nil
    ) {
        let replier = URLRouter.ConversationReplier(composer: composer)
        guard !session.urlRouter.open(url, from: .conversation(replier)) else {
            return
        }
        guard !conversationId.isEmpty else {
            return
        }
        let context: MixinWebContext
        if let appEnvironment {
            context = .init(
                conversationID: conversationId,
                app: appEnvironment.app,
                isAppVerified: appEnvironment.isVerified,
                url: url,
                shareable: shareable
            )
        } else {
            context = .init(conversationID: conversationId, initialURL: url)
        }
        UIApplication.shared.homeNavigationController?.pushWebViewController(context: context)
    }
    
    static func exportLogs(client: MixinClient, conversationID: String) async throws -> URL {
        let connected = await client.connectionState == .connected
        let reachable = NetworkReachabilityManager.default?.isReachable ?? false
        client.logs.conversation(id: conversationID).info(
            category: "Report",
            message: "isReachable:\(reachable), isConnected:\(connected)",
        )
        let files = try await client.logFiles(conversationID: conversationID)
        let name = "\(client.identityNumber)_\(DateFormatter.filename.string(from: Date()))"
        return try Zip.quickZipFiles(files, fileName: name)
    }
    
    private func reportAirDop(conversationId: String) {
        client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [weak self, client] in
            let url = try await Self.exportLogs(client: client, conversationID: conversationId)
            let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            self?.navigationController?.present(controller, animated: true)
        }
    }
    
    private func report(conversationId: String, message: MessageItem?) {
        client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [weak self, client] in
            let developerIdentityNumber = client.identityNumber == "762532" ? "31911" : "762532"
            let localID = try await client.users.fetchUserIDs(identityNumbers: [developerIdentityNumber]).first
            let developerID: String
            if let localID {
                developerID = localID
            } else {
                let response = try await client.http.searchUser(keyword: developerIdentityNumber)
                try await client.users.upsertProfiles([response])
                developerID = response.userID
            }
            guard let developer = try await client.users.fetchItem(id: developerID) else {
                return
            }
            let userID = developer.userId
            if let message = message {
                var log = "[Message][\(message.messageId)][\(message.category)][\(message.status)]...userId:\(message.userId)"
                if ["_IMAGE", "_VIDEO", "_AUDIO", "_LIVE"].contains(where: message.category.hasSuffix) {
                    log += """
                            ...mediaStatus:\(message.mediaStatus ?? "")
                            ...mediaUrl:\(message.mediaUrl ?? "")
                            ...mediaMimeType:\(message.mediaMimeType ?? "")
                            ...mediaSize:\(message.mediaSize ?? 0)
                            ...mediaDuration:\(message.mediaDuration ?? 0)
                            ...mediaLocalIdentifier:\(message.mediaLocalIdentifier ?? "")
                            ...mediaWidth:\(message.mediaWidth ?? 0)
                            ...mediaHeight:\(message.mediaHeight ?? 0)\n
                           """
                    
                    if let mediaUrl = message.mediaUrl, !mediaUrl.isEmpty, !mediaUrl.hasPrefix("http") {
                        if message.category.hasSuffix("_IMAGE") {
                            guard let url = client.attachments.fileURL(for: .photos, filename: mediaUrl) else {
                                return
                            }
                            log += "\(url.path)...fileExists:\(FileManager.default.fileExists(atPath: url.path))...fileSize:\(FileManager.default.fileSize(url.path))"
                        } else if message.category.hasSuffix("_VIDEO") {
                            guard let url = client.attachments.fileURL(for: .videos, filename: mediaUrl) else {
                                return
                            }
                            log += "\(url.path)...fileExists:\(FileManager.default.fileExists(atPath: url.path))...fileSize:\(FileManager.default.fileSize(url.path))"
                        }
                    }
                }
                
                client.logs.conversation(id: conversationId).info(category: "Report", message: log)
            }
            
            let url = try await Self.exportLogs(client: client, conversationID: conversationId)
            guard let targetUrl = client.attachments.fileURL(for: .files, filename: url.lastPathComponent) else {
                return
            }
            do {
                try FileManager.default.createDirectoryIfNotExists(at: targetUrl.deletingLastPathComponent())
                try FileManager.default.copyItem(at: url, to: targetUrl)
                try FileManager.default.removeItem(at: url)
            } catch {
                return
            }
            guard FileManager.default.fileSize(targetUrl.path) > 0 else {
                return
            }
            
            let developConversationId = UUID.uniqueObjectIDString(min(userID, client.userID) + max(userID, client.userID))
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: developConversationId,
                userID: client.userID,
                category: MessageCategory.plainData.rawValue,
                content: nil,
                createdAt: Date().rfc3339String(),
            )
            message.name = url.lastPathComponent
            message.mediaSize = FileManager.default.fileSize(targetUrl.path)
            message.mediaMimeType = FileManager.default.mimeType(ext: url.pathExtension)
            message.mediaURL = url.lastPathComponent
            message.mediaStatus = MediaStatus.pending.rawValue
            
            try await client.enqueueMessage(
                message,
                children: nil,
                owner: developer,
                isGroup: false,
                silent: false,
                expireIn: 0,
            )
            guard let self else {
                return
            }
            let controller = ConversationViewController.instance(session: session, ownerUser: developer)
            navigationController?.pushViewController(afterRoot: controller)
        }
    }
    
    private func deleteForMe(viewModels: [MessageViewModel]) {
        if let playingMessageId = session.audioMessagePlayer.playingMessage?.messageId, viewModels.contains(where: { $0.message.messageId == playingMessageId }) {
            session.audioMessagePlayer.stop()
        }
        for case let viewModel as AttachmentLoadingViewModel in viewModels {
            viewModel.cancelAttachmentLoading()
        }
        let ids = viewModels.map { $0.message.messageId }
        client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client, conversationId] in
            try await client.withMessaging { engine in
                try await engine.deleteMessages(conversationID: conversationId, ids: ids)
            }
        }
        endMultipleSelection()
    }
    
    private func deleteForEveryone(viewModels: [MessageViewModel]) {
        if let playingMessageId = session.audioMessagePlayer.playingMessage?.messageId, viewModels.contains(where: { $0.message.messageId == playingMessageId }) {
            session.audioMessagePlayer.stop()
        }
        for case let viewModel as AttachmentLoadingViewModel in viewModels {
            viewModel.cancelAttachmentLoading()
        }
        let ids = viewModels.map { $0.message.messageId }
        client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client, conversationId] in
            try await client.withMessaging { engine in
                for id in ids {
                    try await engine.recallMessage(messageID: id, conversationID: conversationId)
                }
            }
        }
        endMultipleSelection()
    }
    
    private func showRecallTips(viewModels: [MessageViewModel]) {
        let alc = UIAlertController(title: R.string.localizable.chat_recall_delete_alert(), message: "", preferredStyle: .alert)
        alc.addAction(UIAlertAction(title: R.string.localizable.learn_more(), style: .default, handler: { (_) in
            self.client.userDefaults.user[.hasShownRecallTips] = true
            UIApplication.shared.openURL(url: .recallMessage)
        }))
        alc.addAction(UIAlertAction(title: R.string.localizable.ok(), style: .default, handler: { (_) in
            self.client.userDefaults.user[.hasShownRecallTips] = true
            self.deleteForEveryone(viewModels: viewModels)
        }))
        present(alc, animated: true, completion: nil)
    }
    
    private func reloadWithMessageId(_ messageId: String, scrollUpwards: Bool) {
        let scroll = scrollUpwards ? dataSource.scrollToBottomAndReload : dataSource.scrollToTopAndReload
        let flashingId = self.messageIdToFlashAfterAnimationFinished
        self.messageIdToFlashAfterAnimationFinished = nil
        scroll(messageId, {
            guard let indexPath = self.dataSource?.indexPath(where: { $0.messageId == messageId }) else {
                return
            }
            if scrollUpwards {
                self.tableView.scrollToRow(at: indexPath, at: .bottom, animated: false)
            } else {
                self.tableView.scrollToRow(at: indexPath, at: .top, animated: false)
            }
            self.messageIdToFlashAfterAnimationFinished = flashingId
            self.tableView.scrollToRow(at: indexPath, at: .middle, animated: true)
        })
    }
    
    private func handleTapping(on url: URL) {
        guard !openUrlOutsideApplication(url) else {
            return
        }
        UserOperationAnalytics.tradeSource = .url
        if presentedViewController == nil {
            open(url: url)
        } else {
            dismiss(animated: true) {
                self.open(url: url)
            }
        }
    }
    
    private func handleLongPressing(on url: URL) {
        guard url.scheme != MixinInternalURL.scheme else {
            return
        }
        let alert = UIAlertController(title: url.absoluteString, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: R.string.localizable.open_url(), style: .default, handler: { [weak self, weak alert] (_) in
            UserOperationAnalytics.tradeSource = .url
            guard let self else {
                return
            }
            switch self.presentedViewController {
            case alert, nil:
                self.open(url: url)
            default:
                self.dismiss(animated: true) {
                    self.open(url: url)
                }
            }
        }))
        alert.addAction(UIAlertAction(title: R.string.localizable.copy(), style: .default, handler: { (_) in
            UIPasteboard.general.string = url.absoluteString
            showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
        }))
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        var presenter: UIViewController = self
        while let presentedViewController = presenter.presentedViewController {
            presenter = presentedViewController
        }
        presenter.present(alert, animated: true, completion: nil)
    }
    
    private func viewModel(_ viewModel: MessageViewModel, availabilityForMultipleSelectionWith intent: MultipleSelectionIntent) -> SelectionAvailability {
        let actions = availableActions(for: viewModel.message)
        switch intent {
        case .forward:
            if actions.contains(.forward) {
                if viewModel.message.category == MessageCategory.appCard.rawValue {
                    if viewModel.message.appCard?.isShareable ?? true {
                        return .available
                    } else {
                        let reason = R.string.localizable.app_card_shareable_false()
                        return .visibleButUnavailable(reason: reason)
                    }
                } else if viewModel.message.category.hasSuffix("_LIVE") {
                    if viewModel.message.live?.isShareable ?? true {
                        return .available
                    } else {
                        let reason = R.string.localizable.live_shareable_false()
                        return .visibleButUnavailable(reason: reason)
                    }
                } else if viewModel.message.category.hasSuffix("_AUDIO") {
                    if viewModel.message.isShareable {
                        return .available
                    } else {
                        let reason = R.string.localizable.audio_shareable_false()
                        return .visibleButUnavailable(reason: reason)
                    }
                } else {
                    return .available
                }
            } else {
                return .invisible
            }
        case .delete:
            return actions.contains(.delete) ? .available : .invisible
        }
    }
    

}

// MARK: - Context menu configs
extension ConversationViewController {
    
    private func contextMenuConfigurationForRow(at indexPath: IndexPath) -> UIContextMenuConfiguration? {
        guard !tableView.allowsMultipleSelection, let message = dataSource.viewModel(for: indexPath)?.message else {
            return nil
        }
        let menuChildren = availableActions(for: message).map { (action) -> UIAction in
            UIAction(title: action.title, image: action.image) { (_) in
                guard let indexPath = self.dataSource.indexPath(where: { $0.messageId == message.messageId }) else {
                    return
                }
                if action == .delete || action == .forward || action == .reply {
                    // Wait until context menu animation finished
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        self.perform(action: action, onRowAt: indexPath)
                    }
                } else {
                    self.perform(action: action, onRowAt: indexPath)
                }
            }
        }
        guard !menuChildren.isEmpty else {
            return nil
        }
        let identifier = message.messageId as NSString
        return UIContextMenuConfiguration(identifier: identifier, previewProvider: nil) { (elements) -> UIMenu? in
            UIMenu(title: "", children: menuChildren)
        }
    }
    
    private func previewForContextMenu(with configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let identifier = configuration.identifier as? NSString else {
            return nil
        }
        let messageId = identifier as String
        guard let indexPath = dataSource.indexPath(where: { $0.messageId == messageId }), let cell = tableView.cellForRow(at: indexPath) as? MessageCell, cell.window != nil, let viewModel = dataSource.viewModel(for: indexPath) else {
            return nil
        }
        let param = UIPreviewParameters()
        param.backgroundColor = .clear
        
        if let viewModel = viewModel as? StickerMessageViewModel {
            param.visiblePath = UIBezierPath(roundedRect: viewModel.contentFrame,
                                             cornerRadius: StickerMessageCell.contentCornerRadius)
        } else if let viewModel = viewModel as? AppButtonGroupMessageViewModel {
            param.visiblePath = UIBezierPath(roundedRect: viewModel.contentFrame,
                                             cornerRadius: AppButtonView.cornerRadius)
        } else if let viewModel = viewModel as? AppCardV1MessageViewModel {
            param.visiblePath = UIBezierPath(roundedRect: viewModel.previewFrame,
                                             cornerRadius: AppButtonView.cornerRadius)
        } else {
            if viewModel.style.contains(.received) {
                if viewModel.style.contains(.tail) {
                    param.visiblePath = BubblePath.leftWithTail(frame: viewModel.backgroundImageFrame)
                } else {
                    param.visiblePath = BubblePath.left(frame: viewModel.backgroundImageFrame)
                }
            } else {
                if viewModel.style.contains(.tail) {
                    param.visiblePath = BubblePath.rightWithTail(frame: viewModel.backgroundImageFrame)
                } else {
                    param.visiblePath = BubblePath.right(frame: viewModel.backgroundImageFrame)
                }
            }
        }
        
        return UITargetedPreview(view: cell.messageContentView, parameters: param)
    }
    
}

// MARK: - Embedded classes
extension ConversationViewController {
    
    private enum SelectionAvailability {
        case available
        case visibleButUnavailable(reason: String)
        case invisible
    }
    
    struct Position: CustomDebugStringConvertible {
        let messageId: String
        let offset: CGFloat
        
        var debugDescription: String {
            return "{\(messageId), \(offset)}"
        }
    }
    
    class ResizeInputWrapperGestureRecognizer: UIPanGestureRecognizer {
        
        var hasMovedInputWrapperDuringChangedState = false
        var inputWrapperHeightWhenBegan: CGFloat = 0
        
        override func reset() {
            super.reset()
            hasMovedInputWrapperDuringChangedState = false
        }
        
    }
    
    class FastReplyGestureRecognizer: UIPanGestureRecognizer {
        
        weak var cell: MessageCell?
        
    }
    
}
