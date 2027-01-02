import UIKit
import MixinClient

final class GroupAnnouncementViewController: AnnouncementViewController {
    
    override var announcement: String {
        conversation.announcement
    }
    
    private let client: MixinClient
    private let conversation: ConversationItem
    
    init(client: MixinClient, conversation: ConversationItem) {
        self.client = client
        self.conversation = conversation
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.group_description()
    }
    
    override func saveAction(_ sender: Any) {
        guard !saveButton.isBusy else {
            return
        }
        saveButton.isBusy = true
        Task { [weak self, client, id = conversation.conversationId, newAnnouncement] in
            do {
                let response = try await client.http.updateGroupAnnouncement(
                    conversationID: id,
                    announcement: newAnnouncement,
                )
                try await client.withMessaging { try await $0.saveConversation(response) }
                self?.conversation.announcement = response.announcement
                self?.saveSuccessAction()
            } catch {
                if MixinClientError.isLifecycleInterruption(error) {
                    self?.saveButton.isBusy = false
                } else {
                    self?.saveFailedAction(error: error)
                }
            }
        }
    }
    
}
