import UIKit
import GRDB
import MixinClient

final class GroupProfileViewController: ProfileViewController {
    
    struct IconParticipant: Decodable, FetchableRecord, Sendable, GroupIconMaker.Participant {
        let userId: String
        let userFullName: String
        let userAvatarUrl: String
    }
    
    override var conversationId: String {
        return conversation.conversationId
    }

    override var conversationName: String {
        return conversation.name
    }
    
    override var isMuted: Bool {
        return conversation.isMuted
    }
    
    private let conversation: ConversationItem
    private let previewParticipants: [IconParticipant]?
    private let codeId: String?
    
    private lazy var notMemberPaddingView = NotMemberPaddingView()
    private lazy var imagePicker = AvatarPickerController(parent: self, delegate: self)
    
    private var isMember: Bool
    private var participantsCount: Int?
    private var isAdmin = false
    
    private var eventsTask: Task<Void, Never>?
    private var avatarTask: Task<Void, Never>?
    
    init(session: SignedInSession, conversation: ConversationItem, numberOfParticipants: Int?, isMember: Bool) {
        self.conversation = conversation
        self.previewParticipants = nil
        self.codeId = nil
        self.isMember = isMember
        self.participantsCount = numberOfParticipants
        super.init(session: session)
        modalPresentationStyle = .custom
        transitioningDelegate = BackgroundDismissablePopupPresentationManager.shared
    }
    
    init(
        session: SignedInSession,
        conversation: ConversationItem,
        codeID: String,
        previewParticipants: [IconParticipant],
        participantCount: Int,
    ) {
        self.conversation = conversation
        self.previewParticipants = previewParticipants
        self.codeId = codeID
        self.isMember = false
        self.participantsCount = participantCount
        super.init(session: session)
        modalPresentationStyle = .custom
        transitioningDelegate = BackgroundDismissablePopupPresentationManager.shared
    }
    
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        eventsTask?.cancel()
        avatarTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        badgeImageView.image = R.image.group_indicator_medium()
        badgeImageView.isHidden = false
        reloadData()
        reloadCircles(conversationId: conversationId, userId: nil)
        updatePreferredContentSizeHeight(size: size)
        let client = session.client
        guard codeId == nil else {
            return
        }
        eventsTask = Task { [weak self, id = conversationId] in
            let events = await client.events()
            await self?.reloadParticipants(client: client)
            for await event in events {
                switch event {
                case .conversationSynced(id), .groupParticipantsChanged(id), .conversationStatusChanged(id, _):
                    await self?.reloadParticipants(client: client)
                case let .conversationExpireInChanged(conversationID, expireIn) where conversationID == id:
                    self?.conversation.expireIn = expireIn
                    self?.updateMenuItems()
                default:
                    break
                }
            }
        }
    }
    
    override func didUpdateMuteUntil(_ muteUntil: String) {
        conversation.muteUntil = muteUntil
        reloadData()
    }
    
}

// MARK: - Actions
extension GroupProfileViewController {
    
    @objc func showParticipants() {
        let vc = GroupParticipantsViewController(session: session, conversation: conversation)
        dismissAndPush(vc)
    }
    
    @objc func sendMessage(_ button: BusyButton) {
        dismiss(animated: true)
    }
    
    @objc func joinGroup() {
        guard let codeId, !codeId.isEmpty else {
            return
        }
        relationshipView.isBusy = true
        Task {
            defer { relationshipView.isBusy = false }
            do {
                let response = try await session.client.http.joinConversation(codeID: codeId)
                try await session.client.withMessaging { try await $0.saveConversation(response) }
                guard let item = try await session.client.conversations.fetchItem(id: response.conversationID) else {
                    dismiss(animated: true)
                    return
                }
                checkedDismiss(animated: true) { _ in
                    let vc = ConversationViewController.instance(session: self.session, conversation: item)
                    UIApplication.shared.homeNavigationController?.pushViewController(afterRoot: vc)
                }
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    @objc func showSharedMedia() {
        let vc = SharedMediaViewController.instance(session: session, conversationID: conversationId)
        vc.title = R.string.localizable.shared_media()
        dismissAndPush(vc)
    }
    
    @objc func searchConversation() {
        let vc = InConversationSearchViewController(session: session)
        vc.load(group: conversation)
        vc.title = conversation.name
        dismissAndPush(vc)
    }
    
    @objc func editAnnouncement() {
        let vc = GroupAnnouncementViewController(client: session.client, conversation: conversation)
        dismissAndPush(vc)
    }
    
    @objc func editGroupName() {
        let conversation = self.conversation
        presentEditNameController(title: R.string.localizable.change_name(), text: conversation.name, placeholder: R.string.localizable.new_name()) { [weak self] (name) in
            guard let client = self?.session.client else {
                return
            }
            let hud = Hud()
            hud.show(style: .busy, text: "")
            Task {
                do {
                    let response = try await client.http.updateGroupName(conversationID: conversation.conversationId, name: name)
                    try await client.withMessaging { try await $0.saveConversation(response) }
                    self?.conversation.name = name
                    self?.titleLabel.text = name
                    hud.set(style: .notification, text: R.string.localizable.changed())
                } catch {
                    hud.set(style: .error, text: error.localizedDescription)
                }
                hud.scheduleAutoHidden()
            }
        }
    }
    
    @objc func exitGroupAction() {
        let conversationId = conversation.conversationId
        let alert = UIAlertController(title: R.string.localizable.exit_confirmation(conversation.name), message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.exit_group(), style: .destructive, handler: { (_) in
            let hud = Hud()
            hud.show(style: .busy, text: "")
            let client = self.session.client
            Task {
                do {
                    do {
                        try await client.http.exitConversation(id: conversationId)
                    } catch HTTPClient.HTTPClientError.response(let rejection) where rejection == .forbidden || rejection == .notFound {
                        // Already outside the group.
                    }
                    try Task.checkCancellation()
                    try await client.withMessaging { try await $0.exitGroup(conversationID: conversationId) }
                    self.conversation.status = ConversationStatus.quit.rawValue
                    self.isMember = false
                    self.isAdmin = false
                    self.participantsCount = self.participantsCount.map { max(0, $0 - 1) }
                    self.reloadData()
                    hud.set(style: .notification, text: R.string.localizable.done())
                } catch {
                    hud.set(style: .error, text: error.localizedDescription)
                }
                hud.scheduleAutoHidden()
            }
        }))
        present(alert, animated: true, completion: nil)
    }

    @objc func deleteChatAction() {
        let conversationId = conversation.conversationId
        let alert = UIAlertController(title: R.string.localizable.delete_group_chat_confirmation(conversation.name), message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: R.string.localizable.delete_chat(), style: .destructive, handler: { [weak self](_) in
            let hud = Hud()
            hud.show(style: .busy, text: "")
            guard let self else {
                hud.hide()
                return
            }
            let client = session.client
            Task {
                do {
                    try await client.withMessaging { try await $0.deleteChat(conversationID: conversationId) }
                    self.checkedDismiss(animated: true) { _ in
                        hud.set(style: .notification, text: R.string.localizable.done())
                        hud.scheduleAutoHidden()
                        if UIApplication.shared.currentConversationId() == conversationId {
                            UIApplication.shared.homeNavigationController?.popToRootViewController(animated: true)
                        }
                    }
                } catch {
                    hud.set(style: .error, text: error.localizedDescription)
                    hud.scheduleAutoHidden()
                }
            }
        }))
        present(alert, animated: true, completion: nil)
    }
    
    @objc func editExpiredMessageDuration() {
        let client = session.client
        let controller = MessageExpirationDurationViewController(client: client, conversation: conversation)
        dismissAndPush(controller)
    }
    
    private func reloadParticipants(client: MixinClient) async {
        let id = conversationId
        do {
            let profile = try await client.conversations.fetchGroupProfile(
                conversationID: id,
                accountID: client.userID,
            )
            guard let profile, !Task.isCancelled else {
                return
            }
            isAdmin = profile.isAdmin
            isMember = profile.isMember
            participantsCount = profile.memberCount
            let item = profile.conversation
            conversation.status = item.status
            conversation.name = item.name ?? ""
            conversation.iconUrl = item.iconURL ?? ""
            conversation.announcement = item.announcement ?? ""
            reloadData()
        } catch {
            if !MixinClientError.isLifecycleInterruption(error) {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    @objc private func changeAvatarWithCamera() {
        imagePicker.presentCamera()
    }
    
    @objc private func changeAvatarWithLibrary() {
        imagePicker.presentPhoto()
    }
    
}

// MARK: - AvatarPickerControllerDelegate
extension GroupProfileViewController: AvatarPickerControllerDelegate {
    
    func avatarPickerController(_ controller: AvatarPickerController, didPickImage image: UIImage) {
        let client = session.client
        guard isMember, isAdmin else {
            return
        }
        guard let icon = image.imageByScaling(to: .avatar)?.asBase64Avatar() else {
            alert(R.string.localizable.failed_to_compose_avatar())
            return
        }
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task {
            do {
                let id = conversationId
                guard try await client.participants.isAdmin(conversationID: id, userID: client.userID) else {
                    hud.hide()
                    return
                }
                let response = try await client.http.updateGroupIcon(conversationID: id, icon: icon)
                try await client.withMessaging { try await $0.saveConversation(response) }
                conversation.iconUrl = response.iconURL
                reloadAvatar()
                hud.set(style: .notification, text: R.string.localizable.changed())
            } catch {
                hud.set(style: .error, text: error.localizedDescription)
            }
            hud.scheduleAutoHidden()
        }
    }
    
}

// MARK: - Private works
extension GroupProfileViewController {
    
    class NotMemberPaddingView: UIView {
        
        override var intrinsicContentSize: CGSize {
            return CGSize(width: 320, height: 30)
        }
        
    }
    
    private func reloadData() {
        for view in centerStackView.subviews {
            view.removeFromSuperview()
        }
        
        reloadAvatar()
        titleLabel.text = conversation.name
        updateSubtitle()
        
        if !isMember && codeId != nil {
            resizeRecognizer.isEnabled = false
            relationshipView.style = .joinGroup
            relationshipView.button.removeTarget(nil, action: nil, for: .allEvents)
            relationshipView.button.addTarget(self, action: #selector(joinGroup), for: .touchUpInside)
            centerStackView.addArrangedSubview(relationshipView)
        } else {
            resizeRecognizer.isEnabled = true
        }
        
        if !conversation.announcement.isEmpty {
            descriptionView.label.text = conversation.announcement
            centerStackView.addArrangedSubview(descriptionView)
        }
        
        if isMember || codeId == nil {
            shortcutView.leftShortcutButton.removeTarget(nil, action: nil, for: .allEvents)
            if isMember {
                shortcutView.leftShortcutButton.setImage(R.image.ic_group_member(), for: .normal)
                shortcutView.leftShortcutButton.addTarget(self, action: #selector(showParticipants), for: .touchUpInside)
            } else {
                let notMemberLabel = InsetLabel()
                notMemberLabel.layer.cornerRadius = 8
                notMemberLabel.layer.masksToBounds = true
                notMemberLabel.contentInset = UIEdgeInsets(top: 14, left: 12, bottom: 14, right: 12)
                notMemberLabel.backgroundColor = R.color.background_quaternary()
                notMemberLabel.textAlignment = .center
                notMemberLabel.textColor = R.color.market_red()
                notMemberLabel.setFont(
                    scaledFor: .systemFont(ofSize: 13, weight: .medium),
                    adjustForContentSize: true
                )
                notMemberLabel.text = R.string.localizable.not_a_group_member()
                let notMemberView = UIView()
                notMemberView.backgroundColor = R.color.background()
                notMemberView.addSubview(notMemberLabel)
                centerStackView.addArrangedSubview(notMemberView)
                notMemberLabel.snp.makeConstraints { make in
                    let insets = UIEdgeInsets(top: 10, left: 22, bottom: 0, right: 22)
                    make.edges.equalToSuperview().inset(insets)
                }
                shortcutView.leftShortcutButton.setImage(R.image.group_shortcut_search(), for: .normal)
                shortcutView.leftShortcutButton.addTarget(self, action: #selector(searchConversation), for: .touchUpInside)
            }
            shortcutView.sendMessageButton.removeTarget(nil, action: nil, for: .allEvents)
            shortcutView.sendMessageButton.addTarget(self, action: #selector(sendMessage(_:)), for: .touchUpInside)
            shortcutView.toggleSizeButton.removeTarget(nil, action: nil, for: .allEvents)
            shortcutView.toggleSizeButton.addTarget(self, action: #selector(toggleSize), for: .touchUpInside)
            centerStackView.addArrangedSubview(shortcutView)
        } else {
            centerStackView.addArrangedSubview(notMemberPaddingView)
        }
        
        updateMenuItems()
    }
    
    private func reloadAvatar() {
        avatarTask?.cancel()
        if !conversation.iconUrl.isEmpty {
            avatarImageView.setGroupImage(conversation: conversation)
            return
        }
        avatarImageView.image = R.image.ic_conversation_group()
        let client = session.client
        avatarTask = Task { [weak self, id = conversationId, previewParticipants] in
            let participants: [IconParticipant]
            if let previewParticipants {
                participants = previewParticipants
            } else {
                guard let local = try? await client.participants.fetchGroupIconParticipants(
                    IconParticipant.self,
                    conversationID: id,
                ) else {
                    return
                }
                participants = local
            }
            let image = await Task.detached(priority: .userInitiated) {
                GroupIconMaker.make(participants: participants)
            }.value
            if let image, !Task.isCancelled {
                self?.avatarImageView.image = image
            }
        }
    }
    
    private func updateSubtitle() {
        if let count = participantsCount {
            subtitleLabel.text = R.string.localizable.title_participants_count(count)
        } else {
            subtitleLabel.text = nil
        }
    }
    
    private func updateMenuItems() {
        var groups = [[ProfileMenuItem]]()
        
        guard isMember || codeId == nil else {
            reloadMenu(groups: groups)
            return
        }
        
        groups.append([
            ProfileMenuItem(title: R.string.localizable.shared_media(),
                            subtitle: nil,
                            style: [],
                            action: #selector(showSharedMedia)),
            ProfileMenuItem(title: R.string.localizable.search_conversation(),
                            subtitle: nil,
                            style: [],
                            action: #selector(searchConversation))
        ])
        
        if isAdmin {
            groups.append([
                ProfileMenuItem(
                    title: R.string.localizable.disappearing_message(),
                    subtitle: ExpiredMessageDurationFormatter.string(from: conversation.expireIn),
                    style: [],
                    action: #selector(editExpiredMessageDuration)
                )
            ])
            groups.append( [
                ProfileMenuItem(
                    title: R.string.localizable.edit_group_name(),
                    subtitle: nil,
                    style: [],
                    action: #selector(editGroupName)
                ),
                ProfileMenuItem(
                    title: R.string.localizable.edit_group_description(),
                    subtitle: nil,
                    style: [],
                    action: #selector(editAnnouncement)
                ),
                ProfileMenuItem(
                    title: R.string.localizable.change_group_photo_with_camera(),
                    subtitle: nil,
                    style: [],
                    action: #selector(changeAvatarWithCamera)
                ),
                ProfileMenuItem(
                    title: R.string.localizable.change_group_photo_with_library(),
                    subtitle: nil,
                    style: [],
                    action: #selector(changeAvatarWithLibrary)
                ),
            ])
        }
        let chatBackgroundGroup = [
            ProfileMenuItem(title: R.string.localizable.chat_background(),
                            subtitle: nil,
                            style: [],
                            action: #selector(changeChatBackground))
        ]
        groups.append(chatBackgroundGroup)
        
        if isMember {
            if conversation.isMuted {
                let subtitle: String?
                if let date = conversation.muteUntil.flatMap(Date.init(rfc3339:)) {
                    let rep = DateFormatter.log.string(from: date)
                    subtitle = R.string.localizable.mute_until(rep)
                } else {
                    subtitle = nil
                }
                groups.append([
                    ProfileMenuItem(title: R.string.localizable.muted(),
                                    subtitle: subtitle,
                                    style: [],
                                    action: #selector(mute))
                ])
            } else {
                groups.append([
                    ProfileMenuItem(title: R.string.localizable.mute(),
                                    subtitle: nil,
                                    style: [],
                                    action: #selector(mute))
                ])
            }
        }

        if conversation.status == ConversationStatus.quit.rawValue {
            groups.append([
                ProfileMenuItem(title: R.string.localizable.clear_chat(),
                                subtitle: nil,
                                style: [.destructive],
                                action: #selector(clearChat)),
                ProfileMenuItem(title: R.string.localizable.delete_chat(),
                                subtitle: nil,
                                style: [.destructive],
                                action: #selector(deleteChatAction))
            ])
        } else {
            groups.append([
                ProfileMenuItem(title: R.string.localizable.clear_chat(),
                                subtitle: nil,
                                style: [.destructive],
                                action: #selector(clearChat)),
                ProfileMenuItem(title: R.string.localizable.exit_group(),
                                subtitle: nil,
                                style: [.destructive],
                                action: #selector(exitGroupAction))
            ])
        }
        
        reloadMenu(groups: groups)
        menuStackView.insertArrangedSubview(circleItemView, at: groups.count - 1)
    }
    

}
