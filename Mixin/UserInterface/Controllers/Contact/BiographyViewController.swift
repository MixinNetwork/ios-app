import UIKit
import MixinClient

class BiographyViewController: AnnouncementViewController {
    
    private let client: MixinClient
    private let biography: String
    
    override var announcement: String {
        biography
    }
    
    init(client: MixinClient, biography: String) {
        self.client = client
        self.biography = biography
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.edit_biography()
    }
    
    override func saveAction(_ sender: Any) {
        guard !saveButton.isBusy else {
            return
        }
        saveButton.isBusy = true
        Task { [weak self, client, biography = newAnnouncement] in
            do {
                let account = try await client.http.me(
                    fullName: nil,
                    biography: biography,
                    avatarBase64: nil,
                )
                try await client.updateAccount(account)
                self?.saveSuccessAction()
            } catch {
                self?.saveFailedAction(error: error)
            }
        }
    }
    
}
