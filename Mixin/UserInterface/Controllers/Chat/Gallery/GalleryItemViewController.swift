import MessagingEngine
import MixinClient
import UIKit

class GalleryItemViewController: UIViewController {
    
    let client: MixinClient
    
    struct Action: OptionSet {
        let rawValue: UInt
        
        static let forward = Action(rawValue: 1 << 0)
        static let saveToLibrary = Action(rawValue: 1 << 1)
        static let share = Action(rawValue: 1 << 2)
        static let showInChat = Action(rawValue: 1 << 3)
    }
    
    let operationButton = LargeModernNetworkOperationButton()
    let expiredHintLabel = UILabel()
    let mediaStatusView = UIStackView()
    
    var item: GalleryItem? {
        didSet {
            load(item: item)
        }
    }
    
    var isFocused = false
    
    var image: UIImage? {
        return nil
    }
    
    private var transferObservation: AttachmentTransferObservation?
    private var transferProgress: Double?
    
    weak var galleryViewController: GalleryViewController?
    
    var isReusable: Bool {
        return parent == nil
    }
    
    var supportedActions: Action {
        []
    }
    
    var canPerformInteractiveDismissal: Bool {
        return true
    }
    
    init(client: MixinClient) {
        self.client = client
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        operationButton.addTarget(self, action: #selector(attachmentAction(_:)), for: .touchUpInside)
        expiredHintLabel.text = R.string.localizable.expired()
        expiredHintLabel.font = .preferredFont(forTextStyle: .footnote)
        expiredHintLabel.adjustsFontForContentSizeCategory = true
        expiredHintLabel.textColor = .white
        expiredHintLabel.textAlignment = .center
        mediaStatusView.axis = .vertical
        mediaStatusView.alignment = .fill
        mediaStatusView.spacing = 10
        [operationButton, expiredHintLabel].forEach(mediaStatusView.addArrangedSubview)
        mediaStatusView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mediaStatusView)
        mediaStatusView.snp.makeConstraints { (make) in
            make.center.equalToSuperview()
        }
    }
    
    func prepareForReuse() {
        transferObservation = nil
        transferProgress = nil
        mediaStatusView.isHidden = true
        expiredHintLabel.isHidden = true
        operationButton.style = .finished(showPlayIcon: false)
    }
    
    func set(thumbnail: GalleryItem.Thumbnail) {
        
    }
    
    func load(item: GalleryItem?) {
        transferObservation = nil
        transferProgress = nil
        guard let item else {
            return
        }
        set(thumbnail: item.thumbnail)
        if let mediaStatus = item.mediaStatus {
            layout(mediaStatus: mediaStatus)
        }
        guard item.category != .live, item.mediaStatus == .pending || item.mediaStatus == .canceled else {
            return
        }
        let id = AttachmentID(transcriptID: item.transcriptId, messageID: item.messageId)
        let request = AttachmentTransferRequest(
            id: id,
            directory: item.category == .image ? .photos : .videos,
            status: item.mediaStatus,
        )
        transferObservation = client.attachmentTransfers.observe(
            request,
            automatic: true,
        ) { [weak self] state in
            guard let self, self.item?.messageId == id.messageID, self.item?.transcriptId == id.transcriptID else {
                return
            }
            switch state {
            case .queued:
                transferProgress = 0
            case let .downloading(progress):
                transferProgress = progress
            case .idle, .cancelled, .failed:
                transferProgress = nil
            case .completed, .expired, .uploading:
                return
            }
            layout(mediaStatus: .pending)
        }
    }
    
    func saveToLibrary() {
        
    }
    
    func share() {
        
    }
    
    func layout(mediaStatus: MediaStatus) {
        switch mediaStatus {
        case .pending:
            if let transferProgress {
                mediaStatusView.isHidden = false
                expiredHintLabel.isHidden = true
                operationButton.style = .busy(progress: transferProgress)
            } else {
                fallthrough
            }
        case .canceled:
            mediaStatusView.isHidden = false
            expiredHintLabel.isHidden = true
            operationButton.style = .download
        case .done, .read:
            mediaStatusView.isHidden = true
            expiredHintLabel.isHidden = true
            operationButton.style = .finished(showPlayIcon: false)
        case .expired:
            mediaStatusView.isHidden = false
            expiredHintLabel.isHidden = false
            operationButton.style = .expired
        }
    }
    
    func willBeginInteractiveDismissal() {
        
    }
    
    func didCancelInteractiveDismissal() {
        
    }
    
    @objc func attachmentAction(_ sender: Any) {
        guard let item, item.category != .live else {
            return
        }
        let id = AttachmentID(transcriptID: item.transcriptId, messageID: item.messageId)
        if transferProgress != nil {
            transferProgress = nil
            client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client] in
                try await client.attachmentTransfers.cancel(id)
            }
            layout(mediaStatus: .canceled)
        } else {
            transferProgress = 0
            client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client] in
                try await client.attachmentTransfers.startDownload(id, priority: .userInitiated)
            }
            layout(mediaStatus: .pending)
        }
    }
    
}
