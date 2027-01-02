import UIKit
import MixinClient

class ChatTextSizeViewController: UIViewController {
        
    @IBOutlet weak var wallpaperImageView: WallpaperImageView!
    @IBOutlet weak var tableView: ConversationTableView!
    @IBOutlet weak var fontSizeSlider: FontSizeSlider!
    @IBOutlet weak var textSizeSwitch: UISwitch!
    
    private let session: SignedInSession
    private let previewFonts: MessageFontSet
    private let fontSizeDidChange: () -> Void
    
    private var mockViewModels: [String: [MessageViewModel]] {
        let contents = [
            (userId: session.client.userID, content: R.string.localizable.how_are_you()),
            (userId: "2", content: R.string.localizable.i_am_good())
        ]
        let messages = contents.map { (userId, content) in
            MessageItem(messageId: UUID().uuidString,
                        conversationId: UUID().uuidString,
                        userId: userId,
                        category: MessageCategory.plainText.rawValue,
                        content: content,
                        status: MessageStatus.delivered.rawValue,
                        createdAt: Date().rfc3339String())
        }
        let factory = MessageViewModelFactory(client: session.client, messageFonts: previewFonts)
        return factory.viewModels(with: messages, fits: UIScreen.main.bounds.width).viewModels
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = R.string.localizable.chat_text_size()
        navigationItem.rightBarButtonItem = .button(
            title: R.string.localizable.set(),
            target: self,
            action: #selector(setFontSize(_:))
        )
        view.backgroundColor = .white
        wallpaperImageView.wallpaper = .symbol
        textSizeSwitch.onTintColor = .theme
        let settings = session.client.userDefaults.user
        textSizeSwitch.isOn = settings[.useSystemFont]
        fontSizeSlider.updateFontSize(ChatFontSize(rawValue: settings[.chatFontSizeRawValue]) ?? .regular)
        fontSizeSlider.updateUserInteraction(enabled: !textSizeSwitch.isOn, animated: false)
        fontSizeSlider.addTarget(self, action: #selector(fontSizeChanged), for: .valueChanged)
    }
    
    init?(coder: NSCoder, session: SignedInSession, fontSizeDidChange: @escaping () -> Void) {
        self.session = session
        self.fontSizeDidChange = fontSizeDidChange
        self.previewFonts = MessageFontSet(customSize: session.messageFonts.current.customSize)
        super.init(coder: coder)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Use the session-aware storyboard factory")
    }
    
    class func instance(session: SignedInSession, fontSizeDidChange: @escaping () -> Void) -> ChatTextSizeViewController {
        R.storyboard.setting.chat_text_size { coder in
            ChatTextSizeViewController(coder: coder, session: session, fontSizeDidChange: fontSizeDidChange)
        }
    }
    
    @IBAction func switchAction(_ sender: Any) {
        let useSystemFont = textSizeSwitch.isOn
        previewFonts.update(customSize: useSystemFont ? nil : fontSizeSlider.fontSize)
        fontSizeSlider.updateUserInteraction(enabled: !useSystemFont, animated: true)
        tableView.reloadData()
    }
    
    @IBAction func fontSizeChanged(_ sender: FontSizeSlider) {
        previewFonts.update(customSize: sender.fontSize)
        tableView.reloadData()
    }
    
    @objc private func setFontSize(_ sender: Any) {
        let settings = session.client.userDefaults.user
        settings[.useSystemFont] = textSizeSwitch.isOn
        settings[.chatFontSizeRawValue] = fontSizeSlider.fontSize.rawValue
        let customSize = previewFonts.current.customSize
        if customSize != session.messageFonts.current.customSize {
            session.messageFonts.update(customSize: customSize)
        }
        fontSizeDidChange()
        navigationController?.popViewController(animated: true)
    }
    
}

extension ChatTextSizeViewController: UITableViewDelegate, UITableViewDataSource {
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if let models = mockViewModels.first?.value {
            return models.count
        } else {
            return 0
        }
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let viewModel = viewModel(at: indexPath.row) else {
            return self.tableView.dequeueReusableCell(withReuseId: .unknown, for: indexPath)
        }
        let cell = self.tableView.dequeueReusableCell(withMessage: viewModel.message, for: indexPath)
        if let cell = cell as? MessageCell {
            CATransaction.performWithoutAnimation {
                cell.render(viewModel: viewModel)
                cell.layoutIfNeeded()
            }
        }
        return cell
    }
    
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if let model = viewModel(at: indexPath.row) {
            return model.cellHeight
        } else {
            return 0
        }
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        ConversationDateHeaderView.height
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: ConversationTableView.ReuseId.header.rawValue) as! ConversationDateHeaderView
        header.label.font = previewFonts.current.systemMessage
        if let date = mockViewModels.keys.first {
            header.label.text = DateFormatter.yyyymmdd.date(from: date)?.chatTimeAgo()
        }
        return header
    }
    
}

extension ChatTextSizeViewController {
    
    private func viewModel(at index: Int) -> MessageViewModel? {
        if let models = mockViewModels.first?.value, index < models.count {
            return models[index]
        } else {
            return nil
        }
    }
    
}
