import UIKit
import MixinClient

class GroupCallConfirmationViewController: CallViewController {
    
    private let conversation: ConversationItem
    
    override var membersCountText: String? {
        R.string.localizable.title_participants_count(members.count)
    }
    
    init(conversation: ConversationItem, presenter: CallPresenter) {
        self.conversation = conversation
        super.init(presenter: presenter)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setFunctionSwitchesHidden(true)
        setConnectionButtonsEnabled(true)
        minimizeButton.setImage(R.image.ic_title_close(), for: .normal)
        minimizeButton.tintColor = .white
        titleLabel.text = conversation.name
        statusLabel.text = nil
        membersCollectionView.isHidden = false
        membersCountLabel.text = R.string.localizable.title_participants_count(members.count)
        hangUpStackView.alpha = 0
        acceptStackView.alpha = 1
        acceptButtonTrailingConstraint.priority = .defaultLow
        acceptButtonCenterXConstraint.priority = .defaultHigh
    }
    
    override func minimizeAction(_ sender: Any) {
        hideContentView { [weak self] in
            guard let self else {
                return
            }
            self.presenter?.removeViewControllerAsContainersChildIfNeeded(self)
        }
    }
    
    override func acceptAction(_ sender: Any) {
        presenter?.makeGroupCall(conversation: conversation, invitees: [])
    }
    
    override func learnMoreAboutEncryption() {
        guard let navigationController = UIApplication.shared.homeNavigationController else {
            return
        }
        hideContentView { [weak self] in
            guard let self else {
                return
            }
            self.presenter?.removeViewControllerAsContainersChildIfNeeded(self)
            navigationController.pushWebViewController(
                context: .init(conversationID: "", initialURL: .aboutEncryption)
            )
        }
    }
    
    func loadMembers(with userIDs: [String]) {
        guard let client = presenter?.client else {
            return
        }
        Task { @MainActor [weak self] in
            let members = (try? await client.users.fetchItems(ids: userIDs)) ?? []
            guard let self else {
                return
            }
            self.members = members
            if self.isViewLoaded {
                self.membersCollectionView.reloadData()
                self.membersCountLabel.text = R.string.localizable.title_participants_count(members.count)
                self.view.setNeedsLayout()
                self.view.layoutIfNeeded()
                self.updateMembersCountLabel()
            }
        }
    }
    
}
