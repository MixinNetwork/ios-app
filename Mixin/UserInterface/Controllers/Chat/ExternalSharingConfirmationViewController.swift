import MixinClient
import Alamofire
import MixinStorage
import MixinMarkdown
import UIKit
import WebKit
import SDWebImage
import MessagingEngine

final class ExternalSharingConfirmationViewController: UIViewController {
    
    enum Action {
        case send(conversation: ConversationItem, ownerUser: UserItem)
        case forward
    }
    
    @IBOutlet weak var backgroundView: UIView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var previewWrapperView: UIView!
    @IBOutlet weak var sendButton: RoundedButton!
    
    private lazy var imageView = SDAnimatedImageView()
    private lazy var label = UILabel()
    
    private let session: SignedInSession
    private let sharingContext: ExternalSharingContext
    private var message: Message
    private let webContext: MixinWebContext?
    private let action: Action
    
    init(
        session: SignedInSession,
        sharingContext: ExternalSharingContext,
        message: Message,
        webContext: MixinWebContext?,
        action: Action,
    ) {
        self.session = session
        self.sharingContext = sharingContext
        self.message = message
        self.webContext = webContext
        self.action = action
        let nib = R.nib.externalSharingConfirmationView
        super.init(nibName: nib.name, bundle: nib.bundle)
        modalPresentationStyle = .custom
        transitioningDelegate = BackgroundDismissablePopupPresentationManager.shared
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        backgroundView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        backgroundView.layer.cornerRadius = 10
        switch sharingContext.content {
        case .text(let text):
            loadPreview(forTextMessageWith: text)
        case .image(let url):
            loadPreview(forImageWith: url)
        case .live(let data):
            loadPreview(for: data)
        case .contact(let data):
            loadPreview(forContactWith: data.userID)
        case .post(let text):
            loadPreview(forPostMessageWith: text)
        case .appCard(let data):
            loadPreview(for: data)
        case .sticker(let id, let isAdded):
            loadStickerPreview(stickerId: id, isAdded: isAdded ?? false)
        }
        
        let localizedContentCategory = sharingContext.content.localizedCategory
        if let context = webContext {
            if let app = context.appEnvironment?.app {
                let source = "\(app.name)(\(app.appNumber))"
                titleLabel.text = R.string.localizable.share_message_description(source, localizedContentCategory)
            } else {
                if let source = context.initialURL.host {
                    titleLabel.text = R.string.localizable.share_message_description(source, localizedContentCategory)
                } else {
                    titleLabel.text = R.string.localizable.share_message_description_empty(localizedContentCategory)
                }
            }
        } else {
            titleLabel.text = R.string.localizable.share_message_description_empty(localizedContentCategory)
        }
        
        switch action {
        case .forward:
            sendButton.setTitle(R.string.localizable.forward(), for: .normal)
        case .send:
            sendButton.setTitle(R.string.localizable.send(), for: .normal)
        }
    }
    
    @IBAction func close(_ sender: Any) {
        if case let .image(photoUrl) = sharingContext.content {
            try? FileManager.default.removeItem(at: photoUrl)
        }
        dismiss(animated: true, completion: nil)
    }
    
    @IBAction func performAction(_ sender: Any) {
        switch action {
        case let .send(conversation, ownerUser):
            message.createdAt = Date().rfc3339String()
            let client = session.client
            sendButton.isEnabled = false
            Task {
                do {
                    try await client.enqueueMessage(
                        message,
                        children: nil,
                        owner: ownerUser,
                        isGroup: conversation.isGroup(),
                        silent: false,
                        expireIn: conversation.expireIn,
                    )
                    showAutoHiddenHud(style: .notification, text: R.string.localizable.message_sent())
                    dismiss(animated: true)
                } catch {
                    sendButton.isEnabled = true
                    showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                }
            }
        case .forward:
            dismiss(animated: true) { [message, session] in
                let vc = MessageReceiverViewController(session: session, content: .message(message))
                UIApplication.shared.homeNavigationController?.pushViewController(vc, animated: true)
            }
        }
    }
    
}

extension ExternalSharingConfirmationViewController {
    
    private func loadPreview(forTextMessageWith text: String) {
        label.text = text
        label.setFont(scaledFor: .systemFont(ofSize: 16), adjustForContentSize: true)
        label.textColor = R.color.text()
        label.numberOfLines = 10
        previewWrapperView.addSubview(label)
        label.snp.makeConstraints { (make) in
            make.center.equalToSuperview()
            make.leading.greaterThanOrEqualToSuperview().offset(40)
            make.trailing.lessThanOrEqualToSuperview().offset(-40)
        }
        
        imageView.image = R.image.ic_chat_bubble_right_white()
        previewWrapperView.insertSubview(imageView, belowSubview: label)
        imageView.snp.makeConstraints { (make) in
            let inset = UIEdgeInsets(top: -9, left: -10, bottom: -11, right: -17)
            make.edges.equalTo(label).inset(inset)
        }
        
        sendButton.isEnabled = true
    }
    
    private func loadPreview(forImageWith url: URL) {
        imageView.contentMode = .scaleAspectFit
        imageView.layer.cornerRadius = previewWrapperView.layer.cornerRadius
        imageView.clipsToBounds = true
        imageView.sd_setImage(with: url)
        previewWrapperView.addSubview(imageView)
        imageView.snp.makeConstraints { (make) in
            let inset = UIEdgeInsets(top: 2, left: 2, bottom: 2, right: 2)
            make.edges.equalToSuperview().inset(inset)
        }
        sendButton.isEnabled = true
    }
    
    private func loadPreview(for liveData: TransferLiveData) {
        imageView.layer.cornerRadius = 8
        imageView.clipsToBounds = true
        previewWrapperView.addSubview(imageView)
        
        let ratio: CGFloat
        if liveData.width < 1 || liveData.height < 1 {
            ratio = 1
        } else {
            ratio = CGFloat(liveData.width) / CGFloat(liveData.height)
        }
        imageView.snp.makeConstraints { (make) in
            make.center.equalToSuperview()
            make.width.equalTo(imageView.snp.height).multipliedBy(ratio)
            make.leading.top.greaterThanOrEqualToSuperview().offset(36)
            make.trailing.bottom.lessThanOrEqualToSuperview().offset(-36)
        }
        if let url = URL(string: liveData.thumbURL) {
            imageView.sd_setImage(with: url, completed: nil)
        }
        
        let badgeView = UIImageView(image: R.image.live_badge())
        previewWrapperView.addSubview(badgeView)
        badgeView.snp.makeConstraints { (make) in
            make.top.equalTo(imageView).offset(4)
            make.leading.equalTo(imageView).offset(9)
        }
        
        sendButton.isEnabled = true
    }
    
    private func loadPreview(forContactWith userId: String) {
        let cardView = UIView()
        previewWrapperView.addSubview(cardView)
        cardView.snp.makeConstraints { (make) in
            make.leading.greaterThanOrEqualToSuperview().offset(30)
            make.trailing.lessThanOrEqualToSuperview().offset(-30)
            make.center.equalToSuperview()
        }
        
        imageView.image = R.image.ic_chat_bubble_right_white()
        imageView.setContentHuggingPriority(.almostInexist, for: .horizontal)
        imageView.setContentHuggingPriority(.almostInexist, for: .vertical)
        cardView.addSubview(imageView)
        imageView.snp.makeEdgesEqualToSuperview()
        
        let avatarImageView = AvatarImageView()
        cardView.addSubview(avatarImageView)
        avatarImageView.snp.makeConstraints { (make) in
            make.width.height.equalTo(40)
            make.leading.equalToSuperview().offset(12)
        }
        
        let contentView = ContactMessageCellRightView()
        cardView.addSubview(contentView)
        contentView.snp.makeConstraints { (make) in
            make.leading.equalTo(avatarImageView.snp.trailing).offset(8)
            make.top.equalToSuperview().offset(13)
            make.bottom.equalToSuperview().offset(-15)
            make.trailing.equalToSuperview().offset(-41)
            make.centerY.equalTo(avatarImageView)
        }
        
        Task { [weak avatarImageView, weak contentView, weak sendButton, client = session.client] in
            guard let user = try? await client.localOrRemoteUser(id: userId) else {
                return
            }
            DispatchQueue.main.async {
                guard let contentView = contentView else {
                    return
                }
                avatarImageView?.setImage(with: user)
                contentView.fullnameLabel.text = user.fullName
                contentView.idLabel.text = user.identityNumber
                if let badge = user.badge?.smallImage {
                    contentView.badgeImageView.image = badge
                    contentView.badgeImageView.isHidden = false
                } else {
                    contentView.badgeImageView.isHidden = true
                }
                sendButton?.isEnabled = true
            }
        }
    }
    
    private func loadPreview(forPostMessageWith text: String) {
        let maxNumberOfLines = 10
        var lines = [String]()
        text.enumerateLines { (line, stop) in
            lines.append(line)
            if lines.count == maxNumberOfLines {
                stop = true
            }
        }
        let string = lines.joined(separator: "\n")
        let html = MarkdownConverter.htmlString(from: string, richFormat: false)
        let webView = WKWebView()
        webView.backgroundColor = .clear
        webView.isOpaque = false
        webView.loadHTMLString(html, baseURL: Bundle.main.bundleURL)
        previewWrapperView.addSubview(webView)
        webView.snp.makeConstraints { (make) in
            let inset = UIEdgeInsets(top: 60, left: 40, bottom: 60, right: 40)
            make.edges.equalToSuperview().inset(inset)
        }
        
        imageView.image = R.image.ic_chat_bubble_right_white()
        previewWrapperView.insertSubview(imageView, belowSubview: webView)
        imageView.snp.makeConstraints { (make) in
            let inset = UIEdgeInsets(top: -9, left: -10, bottom: -11, right: -17)
            make.edges.equalTo(webView).inset(inset)
        }
        
        sendButton.isEnabled = true
        let postSuperscript = UIImageView(image: R.image.conversation.ic_message_expand())
        previewWrapperView.addSubview(postSuperscript)
        postSuperscript.snp.makeConstraints { (make) in
            make.top.equalTo(imageView).offset(5)
            make.trailing.equalTo(imageView).offset(-13)
        }
        
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(presentPostPreview))
        imageView.addGestureRecognizer(recognizer)
        imageView.isUserInteractionEnabled = true
        for view in [webView, postSuperscript] {
            view.isUserInteractionEnabled = false
        }
    }
    
    private func loadPreview(for appCardData: AppCardData) {
        let fonts = session.messageFonts.current
        switch appCardData {
        case .v0(let content):
            imageView.image = R.image.ic_chat_bubble_right_white()
            previewWrapperView.addSubview(imageView)
            imageView.snp.makeConstraints { (make) in
                make.leading.greaterThanOrEqualToSuperview().offset(30)
                make.trailing.lessThanOrEqualToSuperview().offset(-30)
                make.center.equalToSuperview()
            }
            
            let iconImageView = UIImageView()
            iconImageView.layer.cornerRadius = 5
            iconImageView.clipsToBounds = true
            imageView.addSubview(iconImageView)
            iconImageView.snp.makeConstraints { (make) in
                make.width.height.equalTo(40)
                make.leading.equalToSuperview().offset(12)
            }
            
            let contentView = CardMessageTitleView()
            contentView.titleLabel.textColor = .text
            contentView.titleLabel.font = fonts.cardTitle
            contentView.titleLabel.adjustsFontForContentSizeCategory = true
            contentView.subtitleLabel.textColor = R.color.text_tertiary()!
            contentView.subtitleLabel.font = fonts.cardSubtitle
            contentView.subtitleLabel.adjustsFontForContentSizeCategory = true
            imageView.addSubview(contentView)
            contentView.snp.makeConstraints { (make) in
                make.leading.equalTo(iconImageView.snp.trailing).offset(8)
                make.top.equalToSuperview().offset(13)
                make.bottom.equalToSuperview().offset(-15)
                make.trailing.equalToSuperview().offset(-41)
                make.centerY.equalTo(iconImageView)
            }
            
            iconImageView.sd_setImage(with: content.iconUrl, completed: nil)
            contentView.titleLabel.text = content.title
            contentView.subtitleLabel.text = content.description
            
            sendButton.isEnabled = true
        case .v1(let content):
            let contentView = UIView()
            previewWrapperView.addSubview(contentView)
            contentView.snp.makeConstraints { (make) in
                make.top.greaterThanOrEqualToSuperview().offset(35)
                make.centerY.equalToSuperview().priority(.high)
                make.leading.equalToSuperview().offset(35)
                make.trailing.equalToSuperview().offset(-35)
            }
            
            imageView.image = R.image.ic_chat_bubble_right_white()
            contentView.addSubview(imageView)
            imageView.snp.makeConstraints { make in
                let insets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: -9)
                make.top.leading.trailing.equalToSuperview().inset(insets)
            }
            
            let cardContentView = AppCardV1MessageCell.CardContentView()
            contentView.addSubview(cardContentView)
            cardContentView.reloadData(
                with: content,
                coverThumbnail: content.cover?.thumbnail(),
                fonts: fonts,
            )
            cardContentView.snp.makeConstraints { (make) in
                let insets = UIEdgeInsets(top: 1, left: 2, bottom: 12, right: 8)
                make.edges.equalTo(imageView).inset(insets)
            }
            
            if content.actions.isEmpty {
                cardContentView.snp.makeConstraints { (make) in
                    make.bottom.equalToSuperview()
                }
            } else {
                final class ButtonsView: AppButtonGroupView {
                    
                    override var intrinsicContentSize: CGSize {
                        CGSize(width: lastLayoutWidth, height: buttonsViewModel.buttonGroupFrame.height)
                    }
                    
                    private let buttonsViewModel: AppButtonGroupViewModel
                    private let actions: [AppCardData.V1Content.Action]
                    
                    private var lastLayoutWidth: CGFloat = 288
                    
                    init(actions: [AppCardData.V1Content.Action], font: UIFont) {
                        self.buttonsViewModel = AppButtonGroupViewModel(font: font)
                        self.actions = actions
                        super.init(frame: .zero)
                        buttonsViewModel.layout(lineWidth: lastLayoutWidth,
                                                contents: actions.map(\.label))
                        layoutButtons(viewModel: buttonsViewModel)
                        for (i, action) in actions.enumerated() {
                            buttonViews[i].setTitle(action.label,
                                                    colorHexString: action.color,
                                                    disclosureIndicator: action.isActionExternal)
                        }
                    }
                    
                    required init?(coder: NSCoder) {
                        fatalError("Not supported")
                    }
                    
                    override func layoutSubviews() {
                        super.layoutSubviews()
                        if bounds.width != lastLayoutWidth {
                            buttonsViewModel.layout(lineWidth: bounds.width, contents: actions.map(\.label))
                            layoutButtons(viewModel: buttonsViewModel)
                            lastLayoutWidth = bounds.width
                            invalidateIntrinsicContentSize()
                        }
                    }
                    
                }
                let buttonsView = ButtonsView(actions: content.actions, font: fonts.appButtonTitle)
                buttonsView.isUserInteractionEnabled = false
                contentView.addSubview(buttonsView)
                buttonsView.snp.makeConstraints { make in
                    make.top.equalTo(imageView.snp.bottom)
                    make.leading.equalToSuperview().offset(-AppButtonView.buttonMargin.leading)
                    make.trailing.equalToSuperview().offset(AppButtonView.buttonMargin.trailing)
                    make.bottom.equalToSuperview()
                }
            }
            
            sendButton.isEnabled = true
        }
    }
    
    private func loadStickerPreview(stickerId: String, isAdded: Bool) {
        let stickerView = AnimatedStickerView()
        stickerView.autoPlayAnimatedImage = true
        previewWrapperView.addSubview(stickerView)
        stickerView.snp.makeConstraints { (make) in
            let inset = UIEdgeInsets(top: 70, left: 70, bottom: 70, right: 70)
            make.edges.equalToSuperview().inset(inset)
        }
        stickerView.load(url: message.mediaURL, persistent: isAdded)
        sendButton.isEnabled = true
    }
    
    @objc private func presentPostPreview() {
        guard message.category.hasSuffix("_POST") else {
            return
        }
        let post = PostWebViewController(session: session, message: message)
        navigationController?.pushViewController(post, animated: true)
    }
    
}

extension ExternalSharingConfirmationViewController {
    
    static func share(
        session: SignedInSession,
        context sharingContext: ExternalSharingContext,
        webContext: MixinWebContext?,
    ) -> Bool {
        let client = session.client
        let hud = Hud()
        hud.show(style: .busy, text: "")
        
        let onScreenConversationID: String? = UIApplication.shared.currentConversationId()
        let conversationID: String?
        let needsConfirmation: Bool
        switch sharingContext.destination {
        case .conversation(let id):
            conversationID = id
            needsConfirmation = true
        case .user(let id):
            conversationID = UUID.uniqueObjectIDString(min(id, client.userID) + max(id, client.userID))
            needsConfirmation = false
        case .none:
            if webContext == nil, let id = onScreenConversationID, case .text = sharingContext.content {
                conversationID = id
                needsConfirmation = false
            } else {
                conversationID = nil
                needsConfirmation = true
            }
        }
        
        var sharingContext = sharingContext
        Task {
            do {
                var message = Message(
                    messageID: UUID().uuidString.lowercased(),
                    conversationID: conversationID ?? "",
                    userID: client.userID,
                    category: "",
                    content: nil,
                    createdAt: Date().rfc3339String(),
                )
                switch sharingContext.content {
                case .text(let text):
                    message.category = MessageCategory.signalText.rawValue
                    message.content = text
                case .image(let imageURL):
                    let response = await AF.request(imageURL).serializingData().response
                    let data = try response.result.get()
                    let mimeType = response.response?.mimeType ?? "image/jpeg"
                    let ext = AttachmentStorageLocation.pathExtension(forMIMEType: mimeType) ?? "jpg"
                    let filename = message.messageID + "." + ext.lowercased()
                    guard let image = UIImage(data: data),
                          let url = client.attachments.fileURL(for: .photos, filename: filename) else {
                        hud.hide()
                        return
                    }
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: url, options: .atomic)
                    message.category = MessageCategory.signalImage.rawValue
                    message.mediaStatus = MediaStatus.pending.rawValue
                    message.thumbImage = image.blurHash()
                    message.mediaMimeType = mimeType
                    message.mediaWidth = Int(image.size.width)
                    message.mediaHeight = Int(image.size.height)
                    message.mediaSize = Int64(data.count)
                    message.mediaURL = filename
                    sharingContext.content = .image(url)
                case .live(let data):
                    message.category = MessageCategory.signalLive.rawValue
                    message.mediaURL = data.url
                    message.mediaWidth = data.width
                    message.mediaHeight = data.height
                    message.thumbURL = data.thumbURL
                    message.content = String(decoding: try JSONEncoder.default.encode(data), as: UTF8.self)
                case .contact(let data):
                    _ = try await client.localOrRemoteUser(id: data.userID)
                    message.category = MessageCategory.signalContact.rawValue
                    message.sharedUserID = data.userID
                case .post(let text):
                    message.category = MessageCategory.signalPost.rawValue
                    message.content = text
                case .appCard(let data):
                    message.category = MessageCategory.appCard.rawValue
                    message.content = try JSONEncoder.default.encode(data).base64EncodedString()
                case .sticker(let id, _):
                    message.category = MessageCategory.signalSticker.rawValue
                    message.stickerID = id
                    if let sticker = try await client.stickers.item(id: id), !sticker.assetURL.isEmpty {
                        message.mediaURL = sticker.assetURL
                        sharingContext.content = .sticker(id, sticker.isAdded)
                    } else {
                        message.mediaURL = try await client.http.stickers(id: id).assetURL
                        sharingContext.content = .sticker(id, false)
                    }
                }
                @MainActor func present(action: Action) {
                    hud.hide()
                    let confirmation = ExternalSharingConfirmationViewController(
                        session: session,
                        sharingContext: sharingContext,
                        message: message,
                        webContext: webContext,
                        action: action,
                    )
                    UIApplication.shared.homeContainerViewController?.present(confirmation, animated: true)
                }
                guard let conversationID else {
                    present(action: .forward)
                    return
                }
                if case .user(let id) = sharingContext.destination {
                    _ = try await client.localOrRemoteUser(id: id)
                }
                let record: Conversation
                if let local = try await client.conversations.fetch(id: conversationID) {
                    record = local
                } else {
                    record = try await client.withMessaging { engine in
                        try await engine.syncConversation(conversationID: conversationID)
                    }
                }
                let member = try await client.participants.fetch(conversationID: conversationID, userID: client.userID)
                guard member != nil, let ownerID = record.ownerID, !ownerID.isEmpty else {
                    hud.set(style: .error, text: R.string.localizable.conversation_not_found())
                    hud.scheduleAutoHidden()
                    return
                }
                let user = try await client.localOrRemoteUser(id: ownerID)
                guard let conversation = try await client.conversations.fetchItem(id: conversationID) else {
                    hud.hide()
                    return
                }
                if needsConfirmation {
                    present(action: .send(conversation: conversation, ownerUser: user))
                } else {
                    message.createdAt = Date().rfc3339String()
                    try await client.enqueueMessage(
                        message,
                        children: nil,
                        owner: user,
                        isGroup: conversation.isGroup(),
                        silent: false,
                        expireIn: conversation.expireIn,
                    )
                    hud.hide()
                    if conversationID != onScreenConversationID {
                        let controller = ConversationViewController.instance(session: session, ownerUser: user)
                        UIApplication.shared.homeNavigationController?.pushViewController(afterRoot: controller)
                    }
                }
            } catch {
                hud.set(style: .error, text: error.localizedDescription)
                hud.scheduleAutoHidden()
            }
        }
        return true
    }
    
}
