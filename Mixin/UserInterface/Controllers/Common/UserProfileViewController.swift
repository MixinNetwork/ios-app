import UIKit
import MixinClient

final class UserProfileViewController: ProfileViewController {
    
    var updateUserFromRemoteAfterReloaded = true
    
    override var conversationId: String {
        let id = session.client.userID
        return UUID.uniqueObjectIDString(min(id, user.userId) + max(id, user.userId))
    }
    
    override var isMuted: Bool {
        return user.isMuted
    }

    override var conversationName: String {
        return user.fullName
    }
    
    override var canBecomeFirstResponder: Bool {
        return true
    }
    
    var user: UserItem! {
        didSet {
            isMe = user.userId == session.client.userID
            relationship = User.Relationship(rawValue: user.relationship) ?? .me
            updateDeveloper()
        }
    }
    
    private lazy var deactivatedHintView = R.nib.accountDeactivatedHintView(withOwner: nil)!
    private lazy var imagePicker = AvatarPickerController(parent: self, delegate: self)
    private lazy var footerLabel = FooterLabel()
    private lazy var expiredMessageItemView: ProfileMenuItemView  = {
        let view = ProfileMenuItemView()
        view.label.text = R.string.localizable.disappearing_message()
        view.subtitleLabel.text = ""
        view.button.addTarget(self, action: #selector(self.editExpiredMessageDuration), for: .touchUpInside)
        return view
    }()
    
    private weak var membershipButton: UIButton?
    
    private var isMe = false
    private var relationship = User.Relationship.me
    private var developer: UserItem?
    private var favoriteAppMenuItemViewIfLoaded: MyFavoriteAppProfileMenuItemView?
    private var favoriteAppViewIfLoaded: ProfileFavoriteAppsView?
    private var sharedAppUsers: [User]?
    private var centerStackViewHeightConstraint: NSLayoutConstraint?
    
    private var accountTask: Task<Void, Never>?
    
    init(session: SignedInSession, user: UserItem) {
        super.init(session: session)
        modalPresentationStyle = .custom
        transitioningDelegate = BackgroundDismissablePopupPresentationManager.shared
        defer {
            // Defer closure escapes from subclass init
            // Make sure user's didSet is called
            self.user = user
        }
    }
    
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        accountTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        title = R.string.localizable.profile()
        size = isMe ? .unavailable : .compressed
        closeButton.isHidden = parent != nil
        titleViewHeightConstraint.constant = isMe ? 48 : 70
        super.viewDidLoad()
        reloadData()
        if user.isCreatedByMessenger {
            reloadFavoriteApps(userId: user.userId, fromRemote: true)
            if !isMe {
                reloadCircles(conversationId: conversationId, userId: user.userId)
                reloadMessageExpiration(conversationId: conversationId)
            }
            let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(longPressAction(_:)))
            recognizer.delegate = self
            view.addGestureRecognizer(recognizer)
            NotificationCenter.default.addObserver(self, selector: #selector(willHideMenu(_:)), name: UIMenuController.willHideMenuNotification, object: nil)
            if isMe {
                let client = session.client
                accountTask = Task { [weak self] in
                    for await _ in await client.accountUpdates() {
                        if let item = try? await client.users.fetchItem(id: client.userID) {
                            self?.handle(user: item)
                        }
                    }
                }
            }
        } else {
            resizeRecognizer.isEnabled = false
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isMe, sharedAppUsers != nil {
            reloadFavoriteApps(userId: user.userId, fromRemote: false)
        }
    }
    
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        return action == #selector(copy(_:))
    }
    
    override func copy(_ sender: Any?) {
        UIPasteboard.general.string = user.identityNumber
    }
    
    override func didUpdateMuteUntil(_ muteUntil: String) {
        user.muteUntil = muteUntil
        reloadData()
    }
    
    @objc func willHideMenu(_ notification: Notification) {
        subtitleLabel.highlightIdentityNumber = false
    }
    
    @objc func longPressAction(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else {
            return
        }
        becomeFirstResponder()
        subtitleLabel.highlightIdentityNumber = true
        if let highlightedRect = subtitleLabel.highlightedRect {
            (view.window as? Window)?.addDismissMenuResponder()
            UIMenuController.shared.showMenu(from: subtitleLabel, rect: highlightedRect)
        }
    }
    
}

// MARK: - UIGestureRecognizerDelegate
extension UserProfileViewController: UIGestureRecognizerDelegate {
    
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let location = gestureRecognizer.location(in: view)
        let area = subtitleLabel.convert(subtitleLabel.bounds, to: view).insetBy(dx: -8, dy: -8)
        return area.contains(location)
    }
    
}

// MARK: - AvatarPickerControllerDelegate
extension UserProfileViewController: AvatarPickerControllerDelegate {
    
    func avatarPickerController(_ controller: AvatarPickerController, didPickImage image: UIImage) {
        guard let avatarBase64 = image.imageByScaling(to: .avatar)?.asBase64Avatar() else {
            alert(R.string.localizable.failed_to_compose_avatar())
            return
        }
        updateProfile(fullName: nil, avatarBase64: avatarBase64)
    }
    
    private func updateProfile(fullName: String?, avatarBase64: String?) {
        let client = session.client
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task {
            do {
                let account = try await client.http.updateProfile(fullName: fullName, avatarBase64: avatarBase64)
                try Task.checkCancellation()
                _ = try await client.updateAccount(account)
                hud.set(style: .notification, text: R.string.localizable.changed())
            } catch {
                hud.set(style: .error, text: error.localizedDescription)
            }
            hud.scheduleAutoHidden()
        }
    }
    
}

// MARK: - Actions
extension UserProfileViewController {
    
    @objc func showFavoriteApps() {
        guard let users = sharedAppUsers else {
            return
        }
        let vc = SharedAppsViewController(session: session)
        vc.transitioningDelegate = BackgroundDismissablePopupPresentationManager.shared
        vc.modalPresentationStyle = .custom
        vc.loadViewIfNeeded()
        vc.titleLabel.text = R.string.localizable.contact_favorite_bots_title(user.fullName)
        vc.users = users
        dismissAndPresent(vc)
    }
    
    @objc func editFavoriteApps() {
        let client = session.client
        let vc = EditFavoriteAppsViewController(client: client)
        if parent != nil {
            navigationController?.pushViewController(vc, animated: true)
        } else {
            dismissAndPush(vc)
        }
    }
    
    @objc func addContact() {
        changeRelationship(.add, name: user.fullName, success: nil)
    }
    
    @objc func sendMessage() {
        guard let navigationController = UIApplication.shared.homeNavigationController else {
            return
        }
        if let vc = navigationController.viewControllers.last as? ConversationViewController, vc.dataSource?.category == .contact && vc.dataSource?.conversation.ownerId == user.userId {
            checkedDismiss(animated: true)
            return
        }
        let vc = ConversationViewController.instance(session: session, ownerUser: user)
        checkedDismiss(animated: true) { _ in
            UIApplication.shared.homeNavigationController?.pushViewController(afterRoot: vc)
        }
    }
    
    @objc func changeAvatarWithCamera() {
        imagePicker.presentCamera()
    }
    
    @objc func changeAvatarWithLibrary() {
        imagePicker.presentPhoto()
    }
    
    @objc func editMyName() {
        presentEditNameController(title: R.string.localizable.edit_name(), text: user.fullName, placeholder: R.string.localizable.name()) { (name) in
            self.updateProfile(fullName: name, avatarBase64: nil)
        }
    }
    
    @objc func editMyBiography() {
        let client = session.client
        let vc = BiographyViewController(client: client, biography: user.biography)
        if parent != nil {
            navigationController?.pushViewController(vc, animated: true)
        } else {
            dismissAndPush(vc)
        }
    }
    
    @objc func changeNumber() {
        let verify = VerifyMobileNumberPINValidationViewController(session: session, intent: .changeMobileNumber)
        if let navigationController {
            navigationController.pushViewController(verify, animated: true)
        } else {
            dismissAndPush(verify)
        }
    }
    
    @objc func openApp() {
        let userId = user.userId
        let userVerified = user.isVerified
        checkedDismiss(animated: true) { _ in
            guard let navigationController = UIApplication.shared.homeNavigationController else {
                return
            }
            let conversationId: String
            if let vc = UIApplication.shared.homeNavigationController?.viewControllers.last as? ConversationViewController {
                conversationId = vc.conversationId
            } else {
                conversationId = self.conversationId
            }
            let client = self.session.client
            Task {
                guard let app = try? await client.apps.fetch(userID: userId) else {
                    return
                }
                client.userDefaults.user.modify(.recentlyUsedAppIDs) { ids in
                    ids.removeAll { $0 == app.appId }
                    ids.insert(app.appId, at: 0)
                    ids = Array(ids.prefix(12))
                }
                navigationController.pushWebViewController(
                    context: .init(conversationID: conversationId, app: app, isAppVerified: userVerified)
                )
            }
        }
    }
    
    @objc func transfer() {
        EventReporting.report(event: .sendStart, tags: ["wallet": "main", "source": "profile"])
        let user: UserItem = self.user
        let selector = MixinTokenSelectorViewController(session: session, intent: .send)
        selector.onSelected = { (token, location) in
            EventReporting.report(event: .sendTokenSelect, tags: ["method": location.asEventMethod])
            EventReporting.report(event: .sendRecipient, tags: ["type": "contact"])
            let inputAmount = TransferInputAmountViewController(session: self.session, tokenItem: token, receiver: .user(user))
            UIApplication.shared.homeNavigationController?.pushViewController(inputAmount, animated: true)
        }
        dismissAndPresent(selector)
    }
    
    @objc func editAlias() {
        presentEditNameController(title: R.string.localizable.edit_name(), text: user.fullName, placeholder: R.string.localizable.name()) { [weak self] (name) in
            self?.changeRelationship(.update, name: name, success: R.string.localizable.changed())
        }
    }
    
    @objc func showDeveloper() {
        guard let developer else {
            return
        }
        let vc = UserProfileViewController(session: session, user: developer)
        dismissAndPresent(vc)
    }
    
    @objc func shareUser() {
        let vc = MessageReceiverViewController(session: session, content: .contact(user.userId))
        dismissAndPush(vc)
    }
    
    @objc func searchConversation() {
        let vc = InConversationSearchViewController(session: session)
        vc.load(user: user, conversationId: conversationId)
        vc.title = user.fullName
        dismissAndPush(vc)
    }
    
    @objc func showSharedMedia() {
        let vc = SharedMediaViewController.instance(session: session, conversationID: conversationId)
        vc.title = R.string.localizable.shared_media()
        dismissAndPush(vc)
    }
    
    @objc func showTransactions() {
        let history = MixinTransactionHistoryViewController(session: session, user: user)
        dismissAndPush(history)
        EventReporting.report(event: .allTransactions, tags: ["source": "profile"])
    }
    
    @objc func groupsInCommon() {
        let vc = GroupsInCommonViewController(session: session, userID: user.userId)
        dismissAndPush(vc)
    }
    
    @objc func callWithMixin() {
        let user = self.user!
        let callPresenter = session.callPresenter
        checkedDismiss(animated: true) { _ in
            callPresenter.makePeerCall(with: user)
        }
    }

    @objc func callPhone() {
        guard let phone = user.phone, !phone.isEmpty, let url = URL(string: "tel://" + phone) else {
            return
        }
        UIApplication.shared.openURL(url: url)
    }
    
    @objc func removeFriend() {
        let hint = user.isBot ? R.string.localizable.remove_bot_hint() : R.string.localizable.remove_contact_hint()
        let removeTitle = user.isBot ? R.string.localizable.remove_bot() : R.string.localizable.remove_contact()
        let alert = UIAlertController(title: hint, message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: removeTitle, style: .destructive, handler: { (_) in
            self.changeRelationship(.remove, name: nil, success: R.string.localizable.deleted())
        }))
        present(alert, animated: true, completion: nil)
    }
    
    @objc func blockUser() {
        let alert = UIAlertController(title: R.string.localizable.block_hint(), message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.block(), style: .destructive, handler: { (_) in
            self.changeRelationship(.block, name: nil, success: R.string.localizable.blocked())
        }))
        present(alert, animated: true, completion: nil)
    }
    
    @objc func unblockUser() {
        changeRelationship(.unblock, name: nil, success: R.string.localizable.changed())
    }
    
    @objc func reportUser() {
        let alert = UIAlertController(title: R.string.localizable.report_and_block(), message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.report(), style: .destructive, handler: { (_) in
            self.changeRelationship(.report, name: nil, success: R.string.localizable.user_is_reported())
        }))
        present(alert, animated: true, completion: nil)
    }
    
    @objc func editExpiredMessageDuration() {
        let client = session.client
        let id = conversationId
        Task {
            do {
                let conversation = try await client.conversations.fetchItem(id: id)
                    ?? ConversationItem(ownerUser: user, id: id)
                let controller = MessageExpirationDurationViewController(client: client, conversation: conversation)
                dismissAndPush(controller)
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    private func changeRelationship(
        _ action: HTTPClient.RelationshipAction,
        name: String?,
        success: String?,
    ) {
        let client = session.client
        let hud = success.map { _ in Hud() }
        hud?.show(style: .busy, text: "")
        relationshipView.isBusy = true
        Task {
            defer {
                relationshipView.isBusy = false
                hud?.scheduleAutoHidden()
            }
            do {
                let updated = try await client.changeRelationship(id: user.userId, fullName: name, action: action)
                if action == .report {
                    presentingViewController?.dismiss(animated: true)
                } else if let updated {
                    handle(user: updated)
                }
                if let success {
                    hud?.set(style: .notification, text: success)
                }
            } catch {
                if let hud {
                    hud.set(style: .error, text: error.localizedDescription)
                } else {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
    @objc private func buyMembership(_ sender: Any) {
        guard let plan = user?.membership?.unexpiredPlan else {
            return
        }
        let buyingPlan = SafeMembership.Plan(userMembershipPlan: plan)
        let plans = MembershipPlansViewController(session: session, selectedPlan: buyingPlan)
        dismissAndPresent(plans)
    }
    
}

// MARK: - Private works
extension UserProfileViewController {
    
    class FooterLabel: UILabel {
        
        convenience init() {
            let frame = CGRect(x: 0, y: 0, width: 414, height: 46)
            self.init(frame: frame)
            backgroundColor = .clear
            textColor = R.color.text_tertiary()!
            font = .preferredFont(forTextStyle: .footnote)
            adjustsFontForContentSizeCategory = true
            numberOfLines = 0
            textAlignment = .center
        }
        
        override var intrinsicContentSize: CGSize {
            let size = super.intrinsicContentSize
            return CGSize(width: size.width, height: size.height + 30)
        }
        
    }
    
    private func reloadData() {
        for view in centerStackView.subviews {
            view.removeFromSuperview()
        }
        for view in menuStackView.subviews {
            view.removeFromSuperview()
        }
        let isMessengerUser = user.isCreatedByMessenger
        
        avatarImageView.setImage(with: user)
        titleLabel.text = user.fullName
        if isMessengerUser {
            subtitleLabel.identityNumber = user.identityNumber
        } else {
            subtitleLabel.identityNumber = nil
        }
        
        badgeImageView.image = user.badge?.mediumImage
        badgeImageView.isHidden = badgeImageView.image == nil
        if user.membership?.unexpiredPlan == nil {
            membershipButton?.removeFromSuperview()
        } else if membershipButton == nil {
            let button = UIButton()
            button.addTarget(self, action: #selector(buyMembership(_:)), for: .touchUpInside)
            headerView.addSubview(button)
            button.snp.makeConstraints { make in
                make.width.height.equalTo(30)
                make.center.equalTo(badgeImageView)
            }
            membershipButton = button
        }
        
        if user.isDeactivated {
            centerStackView.addArrangedSubview(deactivatedHintView)
        } else if isMessengerUser {
            switch relationship {
            case .me, .friend:
                relationshipView.style = .none
            case .stranger:
                if user.isBot {
                    relationshipView.style = .addBot
                } else {
                    relationshipView.style = .addContact
                }
                relationshipView.button.removeTarget(nil, action: nil, for: .allEvents)
                relationshipView.button.addTarget(self, action: #selector(addContact), for: .touchUpInside)
                centerStackView.addArrangedSubview(relationshipView)
            case .blocking:
                relationshipView.style = .unblock
                relationshipView.button.removeTarget(nil, action: nil, for: .allEvents)
                relationshipView.button.addTarget(self, action: #selector(unblockUser), for: .touchUpInside)
                centerStackView.addArrangedSubview(relationshipView)
            }
        }
        
        if !user.biography.isEmpty {
            descriptionView.label.text = user.biography
            centerStackView.addArrangedSubview(descriptionView)
        }
        
        if !isMe, isMessengerUser {
            if let view = favoriteAppViewIfLoaded {
                centerStackView.addArrangedSubview(view)
            }
            
            shortcutView.leftShortcutButton.removeTarget(nil, action: nil, for: .allEvents)
            if user.isDeactivated {
                shortcutView.leftShortcutButton.setImage(R.image.ic_share(), for: .normal)
                shortcutView.leftShortcutButton.addTarget(self, action: #selector(shareUser), for: .touchUpInside)
            } else if user.isBot {
                shortcutView.leftShortcutButton.setImage(R.image.ic_open_app(), for: .normal)
                shortcutView.leftShortcutButton.addTarget(self, action: #selector(openApp), for: .touchUpInside)
            } else {
                shortcutView.leftShortcutButton.setImage(R.image.ic_transfer(), for: .normal)
                shortcutView.leftShortcutButton.addTarget(self, action: #selector(transfer), for: .touchUpInside)
            }
            shortcutView.sendMessageButton.removeTarget(nil, action: nil, for: .allEvents)
            shortcutView.sendMessageButton.addTarget(self, action: #selector(sendMessage), for: .touchUpInside)
            shortcutView.toggleSizeButton.removeTarget(nil, action: nil, for: .allEvents)
            shortcutView.toggleSizeButton.addTarget(self, action: #selector(toggleSize), for: .touchUpInside)
            centerStackView.addArrangedSubview(shortcutView)
        }
        
        if isMe || centerStackView.arrangedSubviews.isEmpty {
            menuStackViewTopConstraint.constant = 24
        } else {
            menuStackViewTopConstraint.constant = 0
        }
        if !isMessengerUser && centerStackView.arrangedSubviews.isEmpty {
            if let constraint = centerStackViewHeightConstraint {
                constraint.isActive = true
            } else {
                let constraint = centerStackView.heightAnchor.constraint(equalToConstant: 38)
                constraint.isActive = true
                centerStackViewHeightConstraint = constraint
            }
        } else {
            centerStackViewHeightConstraint?.isActive = false
        }
        
        if isMe {
            let phoneTitle = if user.isAnonymous {
                R.string.localizable.add_mobile_number()
            } else {
                R.string.localizable.change_phone_number()
            }
            let groups = [
                [ProfileMenuItem(title: R.string.localizable.edit_name(),
                                 subtitle: nil,
                                 style: [],
                                 action: #selector(editMyName)),
                 ProfileMenuItem(title: R.string.localizable.edit_biography(),
                                 subtitle: nil,
                                 style: [],
                                 action: #selector(editMyBiography))],
                [ProfileMenuItem(title: R.string.localizable.change_profile_photo_with_camera(),
                                 subtitle: nil,
                                 style: [],
                                 action: #selector(changeAvatarWithCamera)),
                 ProfileMenuItem(title: R.string.localizable.change_profile_photo_with_library(),
                                 subtitle: nil,
                                 style: [],
                                 action: #selector(changeAvatarWithLibrary))],
                [ProfileMenuItem(title: phoneTitle,
                                 subtitle: user.phone,
                                 style: [],
                                 action: #selector(changeNumber))]
            ]
            reloadMenu(groups: groups)
            
            if favoriteAppMenuItemViewIfLoaded == nil {
                let view = MyFavoriteAppProfileMenuItemView()
                view.avatarStackView.iconLength = 27
                view.button.addTarget(self, action: #selector(editFavoriteApps), for: .touchUpInside)
                menuStackView.insertArrangedSubview(view, at: 0)
                favoriteAppMenuItemViewIfLoaded = view
            }
            menuStackView.insertArrangedSubview(favoriteAppMenuItemViewIfLoaded!, at: 0)
            
            if let createdAt = user.createdAt.flatMap(Date.init(rfc3339:)) {
                let rep = DateFormatter.dateSimple.string(from: createdAt)
                footerLabel.text = R.string.localizable.joined_in(rep)
                menuStackView.addArrangedSubview(footerLabel)
            }
        } else if isMessengerUser {
            var groups = [[ProfileMenuItem]]()
            
            let shareUserItem = ProfileMenuItem(title: R.string.localizable.share_contact(),
                                                subtitle: nil,
                                                style: [],
                                                action: #selector(shareUser))
            groups.append([shareUserItem])
            
            let sharedMediaAndSearchGroup = [
                ProfileMenuItem(title: R.string.localizable.shared_media(),
                                subtitle: nil,
                                style: [],
                                action: #selector(showSharedMedia)),
                ProfileMenuItem(title: R.string.localizable.search_conversation(),
                                subtitle: nil,
                                style: [],
                                action: #selector(searchConversation))
            ]
            groups.append(sharedMediaAndSearchGroup)
            let chatBackgroundGroup = [
                ProfileMenuItem(title: R.string.localizable.chat_background(),
                                subtitle: nil,
                                style: [],
                                action: #selector(changeChatBackground))
            ]
            groups.append(chatBackgroundGroup)
            
            let muteAndTransactionGroup: [ProfileMenuItem] = {
                var group: [ProfileMenuItem]
                if user.isMuted {
                    let subtitle: String?
                    if let date = user.muteUntil.flatMap(Date.init(rfc3339:)) {
                        let rep = DateFormatter.log.string(from: date)
                        subtitle = R.string.localizable.mute_until(rep)
                    } else {
                        subtitle = nil
                    }
                    group = [ProfileMenuItem(title: R.string.localizable.muted(),
                                             subtitle: subtitle,
                                             style: [],
                                             action: #selector(mute))]
                } else {
                    group = [ProfileMenuItem(title: R.string.localizable.mute(),
                                             subtitle: nil,
                                             style: [],
                                             action: #selector(mute))]
                }
                if relationship == .friend {
                    group.append(ProfileMenuItem(title: R.string.localizable.edit_name(),
                                                 subtitle: nil,
                                                 style: [],
                                                 action: #selector(editAlias)))
                }
                return group
            }()
            groups.append(muteAndTransactionGroup)

            if !user.isBot {
                let callGroup: [ProfileMenuItem] = {
                    var group = [ProfileMenuItem(title: R.string.localizable.call_with_mixin(),
                                                 subtitle: nil,
                                                 style: [],
                                                 action: #selector(callWithMixin))]
                    if let number = user.phone, !number.isEmpty {
                        group.append(ProfileMenuItem(title: R.string.localizable.phone_call(),
                                                     subtitle: number,
                                                     style: [],
                                                     action: #selector(callPhone)))
                    }
                    return group
                }()
                groups.append(callGroup)
            }
            
            let editAliasAndBotRelatedGroup: [ProfileMenuItem] = {
                var group = [ProfileMenuItem]()
                if user.isBot && user.appCreatorId != session.client.userID {
                    group.append(ProfileMenuItem(title: R.string.localizable.developer(),
                                                 subtitle: nil,
                                                 style: [],
                                                 action: #selector(showDeveloper)))
                }
                group.append(ProfileMenuItem(title: R.string.localizable.transactions(),
                                             subtitle: nil,
                                             style: [],
                                             action: #selector(showTransactions)))
                return group
            }()
            if !editAliasAndBotRelatedGroup.isEmpty {
                groups.append(editAliasAndBotRelatedGroup)
            }
            
            if !user.isBot {
                let groupsInCommonGroup = [ProfileMenuItem(title: R.string.localizable.groups_in_common(),
                                                           subtitle: nil,
                                                           style: [],
                                                           action: #selector(groupsInCommon))]
                groups.append(groupsInCommonGroup)
            }
            
            let contactRelationshipGroup: [ProfileMenuItem] = {
                var group: [ProfileMenuItem]
                switch relationship {
                case .me:
                    group = []
                case .friend:
                    let removeTitle = user.isBot ? R.string.localizable.remove_bot() : R.string.localizable.remove_contact()
                    group = [ProfileMenuItem(title: removeTitle,
                                             subtitle: nil,
                                             style: [.destructive],
                                             action: #selector(removeFriend))]
                case .stranger:
                    group = [ProfileMenuItem(title: R.string.localizable.block(),
                                             subtitle: nil,
                                             style: [.destructive],
                                             action: #selector(blockUser))]
                case .blocking:
                    group = [ProfileMenuItem(title: R.string.localizable.unblock(),
                                             subtitle: nil,
                                             style: [.destructive],
                                             action: #selector(unblockUser))]
                }
                group.append(ProfileMenuItem(title: R.string.localizable.clear_chat(),
                                             subtitle: nil,
                                             style: [.destructive],
                                             action: #selector(clearChat)))
                return group
            }()
            groups.append(contactRelationshipGroup)
            
            let reportItem = ProfileMenuItem(title: R.string.localizable.report(),
                                             subtitle: nil,
                                             style: [.destructive],
                                             action: #selector(reportUser))
            groups.append([reportItem])
            
            reloadMenu(groups: groups)
            menuStackView.insertArrangedSubview(circleItemView, at: groups.count - 2)
            menuStackView.insertArrangedSubview(expiredMessageItemView, at: 2)
        } else {
            reloadMenu(groups: [])
        }
        
        view.frame.size.width = view.superview?.bounds.width ?? (view.window?.bounds.width ?? UIScreen.main.bounds.width)
        updatePreferredContentSizeHeight(size: size)
        
        if updateUserFromRemoteAfterReloaded {
            updateUserFromRemoteAfterReloaded = false
            let client = session.client
            Task { [weak self, id = user.userId] in
                guard let _ = try? await client.refreshUserProfile(id: id),
                      let item = try? await client.users.fetchItem(id: id)
                else {
                    return
                }
                self?.handle(user: item)
            }
        }
    }
    
    private func reloadFavoriteApps(userId: String, fromRemote: Bool) {
        let client = session.client
        Task { [weak self] in
            if let users = try? await client.users.favoriteApps(userID: userId) {
                self?.sharedAppUsers = users
                self?.updateFavoriteAppView(users: users)
            }
            guard fromRemote else {
                return
            }
            do {
                let apps = try await client.http.favoriteApps(userID: userId)
                let profiles = apps.isEmpty ? [] : try await client.http.fetchUsers(ids: apps.map(\.appID))
                try Task.checkCancellation()
                try await client.users.upsertProfiles(profiles)
                try await client.users.replaceFavoriteApps(
                    userID: userId,
                    apps: apps.map { ($0.appID, $0.createdAt ?? "") },
                )
                self?.reloadFavoriteApps(userId: userId, fromRemote: false)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.warning(category: "UserProfile", message: "Failed to refresh favorite apps: \(error)")
                }
            }
        }
    }
    
    private func handle(user: UserItem) {
        self.user = user
        if let animator = sizeAnimator {
            animator.addCompletion { _ in
                self.reloadData()
            }
        } else {
            reloadData()
        }
    }
    
    private func updateDeveloper() {
        developer = nil
        let client = session.client
        guard let id = user.appCreatorId else {
            return
        }
        Task { [weak self] in
            do {
                let developer = try await client.localOrRemoteUser(id: id)
                if self?.user.appCreatorId == id {
                    self?.developer = developer
                }
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    private func updateFavoriteAppView(users: [User]) {
        if isMe {
            favoriteAppMenuItemViewIfLoaded?.avatarStackView.users = users
        } else {
            if users.isEmpty {
                favoriteAppViewIfLoaded?.removeFromSuperview()
                favoriteAppViewIfLoaded = nil
            } else {
                if favoriteAppViewIfLoaded == nil {
                    let view = R.nib.profileFavoriteAppsView(withOwner: nil)!
                    view.button.addTarget(self, action: #selector(showFavoriteApps), for: .touchUpInside)
                    if let shortcut = shortcutViewIfLoaded, let index = centerStackView.arrangedSubviews.firstIndex(of: shortcut) {
                        centerStackView.insertArrangedSubview(view, at: index)
                    } else {
                        centerStackView.addArrangedSubview(view)
                    }
                    favoriteAppViewIfLoaded = view
                }
                favoriteAppViewIfLoaded?.avatarStackView.users = users
            }
            view.layoutIfNeeded()
            updatePreferredContentSizeHeight(size: size)
        }
    }
    
    private func reloadMessageExpiration(conversationId: String) {
        expiredMessageItemView.button.isEnabled = false
        Task {
            let conversation = try? await session.client.conversations.fetchItem(id: conversationId)
            if let conversation, conversation.isExpirationResolved {
                expiredMessageItemView.subtitleLabel.text = ExpiredMessageDurationFormatter.string(from: conversation.expireIn)
            } else {
                expiredMessageItemView.subtitleLabel.text = nil
            }
            expiredMessageItemView.button.isEnabled = true
        }
    }
    
}
