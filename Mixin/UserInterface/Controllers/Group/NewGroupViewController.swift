import UIKit
import MixinClient
import MixinReporting

final class NewGroupViewController: UIViewController {
    
    @IBOutlet weak var groupImageView: CornerImageView!
    @IBOutlet weak var participentLabel: UILabel!
    @IBOutlet weak var nameTextField: UITextField!
    @IBOutlet weak var createButton: RoundedButton!
    
    private let session: SignedInSession
    private let randomID = UUID().uuidString.lowercased()
    private let members: [UserItem]
    
    private var groupName: String {
        nameTextField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    
    init(session: SignedInSession, members: [UserItem]) {
        self.session = session
        self.members = members
        let nib = R.nib.newGroupView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.new_group()
        Task { [weak self, client = session.client, members] in
            let account = await client.account
            let owner = GroupProfileViewController.IconParticipant(
                userId: account.userID,
                userFullName: account.fullName,
                userAvatarUrl: account.avatarURL,
            )
            let participants = [owner] + members.prefix(3).map {
                GroupProfileViewController.IconParticipant(
                    userId: $0.userId,
                    userFullName: $0.fullName,
                    userAvatarUrl: $0.avatarUrl,
                )
            }
            let image = await Task.detached(priority: .userInitiated) {
                GroupIconMaker.make(participants: participants)
            }.value
            self?.groupImageView.image = image
        }
        nameTextField.delegate = self
        participentLabel.text = R.string.localizable.title_participants_count(members.count + 1)
        createButton.snp.makeConstraints { make in
            make.bottom.equalTo(view.keyboardLayoutGuide.snp.top)
                .offset(-20)
                .priority(.high)
        }
        nameTextField.becomeFirstResponder()
    }
    
    @IBAction func updateCreateButton(_ sender: Any) {
        createButton.isEnabled = !groupName.isEmpty
    }
    
    @IBAction func createAction(_ sender: Any) {
        guard !createButton.isBusy else {
            return
        }
        
        createButton.isBusy = true
        
        let client = session.client
        let conversationID = Self.groupConversationID(
            ownerID: client.userID,
            groupName: groupName,
            participantUserIDs: members.map(\.userId),
            randomID: randomID,
        )
        let request = CreateConversationRequest(
            conversationID: conversationID,
            name: groupName,
            category: ConversationCategory.group.rawValue,
            participants: members.map { ParticipantRequest(userID: $0.userId, role: "") },
            randomID: randomID,
        )
        Task { [weak self] in
            defer { self?.createButton.isBusy = false }
            do {
                let response = try await client.http.conversations(request)
                try await client.withMessaging { try await $0.saveConversation(response) }
                let id = response.conversationID
                if response.iconURL.isEmpty, let image = self?.groupImageView.image {
                    do {
                        try await GroupIconSaver.saveNewGroupIcon(
                            image: image,
                            conversationID: id,
                            client: client,
                        )
                    } catch {
                        if !MixinClientError.isLifecycleInterruption(error) {
                            ErrorReporting.report(error: error)
                        }
                    }
                }
                guard let conversation = try await client.conversations.fetchItem(id: id) else {
                    throw MessagingEngineError.invalidConversation(id)
                }
                guard let self else {
                    return
                }
                nameTextField.resignFirstResponder()
                let vc = ConversationViewController.instance(session: session, conversation: conversation)
                navigationController?.pushViewController(afterRoot: vc)
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    showAutoHiddenHud(style: .error, text: error.localizedDescription)
                }
            }
        }
    }
    
}

extension NewGroupViewController: UITextFieldDelegate {
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }
    
}

extension NewGroupViewController {
    
    static func groupConversationID(
        ownerID: String,
        groupName: String,
        participantUserIDs: [String],
        randomID: String,
    ) -> String {
        var id = UUID.uniqueObjectIDString(sorting: [ownerID, groupName])
        id = UUID.uniqueObjectIDString(sorting: [id, randomID])
        let sortedParticipantIDs = participantUserIDs.sorted()
        for participantID in sortedParticipantIDs {
            id = UUID.uniqueObjectIDString(sorting: [id, participantID])
        }
        return id
    }
    
}
