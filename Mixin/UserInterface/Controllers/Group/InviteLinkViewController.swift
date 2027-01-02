import UIKit
import MixinClient

final class InviteLinkViewController: UIViewController {
    
    @IBOutlet weak var iconImageView: AvatarImageView!
    @IBOutlet weak var groupNameLabel: UILabel!
    @IBOutlet weak var linkLabel: UILabel!
    
    private let client: MixinClient
    private let conversation: ConversationItem
    
    init(client: MixinClient, conversation: ConversationItem) {
        self.client = client
        self.conversation = conversation
        let nib = R.nib.inviteLinkView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard is not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.invite_to_group_via_link()
        navigationItem.rightBarButtonItem = .tintedIcon(
            image: R.image.ic_title_more(),
            target: self,
            action: #selector(confirmRevokeLink(_:))
        )
        iconImageView.setGroupImage(with: conversation.iconUrl)
        groupNameLabel.text = conversation.name
        linkLabel.text = conversation.codeUrl
    }
    
    @IBAction func shareLinkAction(_ sender: UITapGestureRecognizer) {
        guard let codeURL = conversation.codeUrl else {
            return
        }
        let controller = UIActivityViewController(activityItems: [codeURL], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = sender.view
        present(controller, animated: true)
    }
    
    @IBAction func copyLinkAction(_ sender: Any) {
        UIPasteboard.general.string = conversation.codeUrl
        showAutoHiddenHud(style: .notification, text: R.string.localizable.copied())
    }
    
    @IBAction func qrCodeAction(_ sender: Any) {
        let conversation = self.conversation
        guard let code = conversation.codeUrl else {
            return
        }
        let qrCode = QRCodeViewController(
            title: conversation.name,
            content: code,
            foregroundColor: .black,
            description: R.string.localizable.group_qr_code_prompt(),
            centerContent: .avatar({ $0.setGroupImage(conversation: conversation) })
        )
        present(qrCode, animated: true)
    }
    
    @objc private func confirmRevokeLink(_ button: UIBarButtonItem) {
        let alc = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        alc.addAction(UIAlertAction(title: R.string.localizable.reset_link(), style: .default) { [weak self] _ in
            guard let self else {
                return
            }
            navigationItem.rightBarButtonItem = .busyIndicator()
            Task { [weak self, client, id = conversation.conversationId] in
                defer { self?.navigationItem.rightBarButtonItem = button }
                do {
                    let response = try await client.http.rotateGroupInviteLink(conversationID: id)
                    try await client.withMessaging {
                        try await $0.updateGroupInviteLink(conversationID: id, codeURL: response.codeURL)
                    }
                    self?.conversation.codeUrl = response.codeURL
                    self?.linkLabel.text = response.codeURL
                } catch {
                    if !MixinClientError.isLifecycleInterruption(error) {
                        showAutoHiddenHud(style: .error, text: error.localizedDescription)
                    }
                }
            }
        })
        alc.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel))
        alc.popoverPresentationController?.sourceItem = button
        present(alc, animated: true)
    }
    
}
