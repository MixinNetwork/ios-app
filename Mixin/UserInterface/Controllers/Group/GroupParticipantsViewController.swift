import UIKit
import MixinClient

final class GroupParticipantsViewController: UserItemPeerViewController<GroupParticipantCell> {
    
    private let session: SignedInSession
    private let conversation: ConversationItem
    
    private var myRole = ""
    private var eventsTask: Task<Void, Never>?
    private var lifecycleTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    
    init(session: SignedInSession, conversation: ConversationItem) {
        self.session = session
        self.conversation = conversation
        super.init(client: session.client)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        eventsTask?.cancel()
        lifecycleTask?.cancel()
        refreshTask?.cancel()
        loadTask?.cancel()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.participants()
    }
    
    override func initData() {
        let id = conversation.conversationId
        eventsTask = Task { [weak self, client] in
            let events = await client.events()
            self?.reloadParticipants()
            self?.refreshTask = Task { [weak self] in
                do {
                    try await client.withMessaging { try await $0.refreshGroup(conversationID: id) }
                    // The sync event can precede the fetch of missing user profiles.
                    self?.reloadParticipants()
                } catch {
                    if !MixinClientError.isLifecycleInterruption(error) {
                        client.logs.general.warning(category: "Group", message: "Refresh group: \(error)")
                    }
                }
            }
            for await event in events {
                switch event {
                case .conversationSynced(id), .groupParticipantsChanged(id), .conversationStatusChanged(id, _):
                    self?.reloadParticipants()
                default:
                    break
                }
            }
        }
        lifecycleTask = Task { [weak self, client] in
            for await event in await client.lifecycleEvents() {
                switch event {
                case .didResumeAccess:
                    self?.reloadParticipants()
                default:
                    break
                }
            }
        }
    }
    
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        searchBoxView.textField.resignFirstResponder()
        tableView.deselectRow(at: indexPath, animated: true)
        guard let cell = tableView.cellForRow(at: indexPath) as? GroupParticipantCell, !cell.activityIndicator.isAnimating else {
            return
        }
        let user = self.user(at: indexPath)
        guard user.userId != client.userID else {
            return
        }
        let alc = UIAlertController(title: nil, message: user.fullName, preferredStyle: .actionSheet)
        alc.addAction(UIAlertAction(title: R.string.localizable.info(), style: .default, handler: { (action) in
            let vc = UserProfileViewController(session: self.session, user: user)
            self.present(vc, animated: true)
        }))
        alc.addAction(UIAlertAction(title: R.string.localizable.send_message(), style: .default, handler: { (action) in
            guard user.isCreatedByMessenger else {
                return
            }
            let vc = ConversationViewController.instance(session: self.session, ownerUser: user)
            self.navigationController?.pushViewController(afterRoot: vc)
        }))
        
        let isOwner = myRole == Participant.Role.owner.rawValue
        if isOwner {
            let title = user.role.isEmpty
                ? R.string.localizable.make_group_admin()
                : R.string.localizable.dismiss_as_admin()
            alc.addAction(UIAlertAction(title: title, style: .default) { _ in
                self.updateParticipant(userID: user.userId, action: .setAdmin(user.role.isEmpty))
            })
        }
        if isOwner || (user.role.isEmpty && !myRole.isEmpty) {
            alc.addAction(UIAlertAction(title: R.string.localizable.remove_from_group(), style: .destructive) { _ in
                self.updateParticipant(userID: user.userId, action: .remove)
            })
        }
        alc.popoverPresentationController?.sourceView = cell
        alc.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        present(alc, animated: true, completion: nil)
    }
    
    @objc private func presentAdminActions(_ sender: UIBarButtonItem) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: R.string.localizable.add_participants(), style: .default, handler: { (_) in
            let id = self.conversation.conversationId
            let vc = AddMemberViewController(session: self.session, appendingTo: id)
            self.navigationController?.pushViewController(vc, animated: true)
        }))
        sheet.addAction(UIAlertAction(title: R.string.localizable.invite_to_group_via_link(), style: .default, handler: { (_) in
            let vc = InviteLinkViewController(client: self.client, conversation: self.conversation)
            self.navigationController?.pushViewController(vc, animated: true)
        }))
        sheet.popoverPresentationController?.sourceItem = sender
        if #unavailable(iOS 26.0) {
            sheet.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        }
        present(sheet, animated: true, completion: nil)
    }
    
    private func reloadParticipants() {
        loadTask?.cancel()
        loadTask = Task { [weak self, client, id = conversation.conversationId] in
            do {
                let (participants, codeURL) = try await client.readChat { chat in
                    let users = try chat.participants(UserItem.self, conversationID: id)
                    let codeURL = try chat.groupInviteLink(conversationID: id)
                    return (users, codeURL)
                }
                guard let self, !Task.isCancelled else {
                    return
                }
                conversation.codeUrl = codeURL
                models = participants
                myRole = participants.first { $0.userId == client.userID }?.role ?? ""
                let isAdmin = myRole == Participant.Role.admin.rawValue || myRole == Participant.Role.owner.rawValue
                if isAdmin && participants.count < maxGroupMemberCount {
                    navigationItem.rightBarButtonItem = .tintedIcon(
                        image: R.image.ic_title_add(),
                        target: self,
                        action: #selector(presentAdminActions(_:)),
                    )
                } else {
                    navigationItem.rightBarButtonItem = nil
                }
                if let searchingKeyword {
                    search(keyword: searchingKeyword)
                } else {
                    tableView.reloadData()
                }
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
    private func updateParticipant(userID: String, action: HTTPClient.GroupParticipantAction) {
        cell(for: userID)?.startLoading()
        Task { [weak self, client, id = conversation.conversationId] in
            defer { self?.cell(for: userID)?.stopLoading() }
            do {
                try await client.http.updateGroupParticipant(
                    conversationID: id,
                    userID: userID,
                    action: action,
                )
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
    private func cell(for userID: String) -> GroupParticipantCell? {
        guard let indexPaths = tableView.indexPathsForVisibleRows else {
            return nil
        }
        guard let indexPath = indexPaths.first(where: { self.user(at: $0).userId == userID }) else {
            return nil
        }
        return tableView.cellForRow(at: indexPath) as? GroupParticipantCell
    }
    
}
