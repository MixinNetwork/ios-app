import UIKit
import MixinFoundation
import AVFoundation
import MessagingEngine
import MixinClient
import MixinStorage

class MessageReceiverViewController: PeerViewController<[MessageReceiver], CheckmarkPeerCell, MessageReceiverSearchResult> {
    
    override class var showSelectionsOnTop: Bool {
        true
    }
    
    private let session: SignedInSession
    private let messageContent: MessageContent
    
    private lazy var sendButton: UIBarButtonItem = .button(
        title: R.string.localizable.send(),
        target: self,
        action: #selector(send(_:)),
    )
    
    private var selections: [MessageReceiver] = [] {
        didSet {
            sendButton.isEnabled = selections.count > 0
        }
    }
    
    init(session: SignedInSession, content: MessageContent) {
        self.session = session
        self.messageContent = content
        super.init(client: session.client)
        title = R.string.localizable.share_to()
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = sendButton
        selections = [] // Disable the button
        tableView.allowsMultipleSelection = true
        collectionView.dataSource = self
    }
    
    override func initData() {
        Task { [weak self, client] in
            do {
                let (users, recent) = try await client.readChat { db in
                    let users = try db.contacts(UserItem.self)
                    let conversations = try db.conversations(ConversationItem.self)
                    let owners = Dictionary(uniqueKeysWithValues: users.map { ($0.userId, $0) })
                    let recent = try conversations.compactMap { conversation in
                        let id = conversation.ownerId
                        let owner = try owners[id] ?? db.user(UserItem.self, id: id)
                        return MessageReceiver(conversation: conversation, owner: owner)
                    }
                    return (users, recent)
                }
                guard let self else {
                    return
                }
                sectionTitles = [
                    R.string.localizable.recent_chats(),
                    R.string.localizable.contacts(),
                    R.string.localizable.bots(),
                ]
                let userID = client.userID
                models = [
                    recent,
                    users.filter { !$0.isBot }.map { MessageReceiver(user: $0, userID: userID) },
                    users.filter(\.isBot).map { MessageReceiver(user: $0, userID: userID) },
                ]
                tableView.reloadData()
                reloadTableViewSelections()
                if let searchingKeyword {
                    search(keyword: searchingKeyword)
                }
            } catch {
                client.logs.general.error(category: "Recipients", message: "\(error)")
            }
        }
    }
    
    override func search(keyword: String) {
        queue.operations
            .filter({ $0 != initDataOperation })
            .forEach({ $0.cancel() })
        let op = BlockOperation()
        let receivers = self.models
        op.addExecutionBlock { [unowned op, weak self] in
            guard self != nil, !op.isCancelled else {
                return
            }
            let uniqueReceivers = Set(receivers.flatMap({ $0 }))
            let searchResults = uniqueReceivers
                .filter { $0.matches(lowercasedKeyword: keyword) }
                .map { MessageReceiverSearchResult(receiver: $0, keyword: keyword) }
            DispatchQueue.main.sync {
                guard let weakSelf = self, !op.isCancelled else {
                    return
                }
                weakSelf.searchingKeyword = keyword
                weakSelf.searchResults = [searchResults]
                weakSelf.tableView.reloadData()
                weakSelf.reloadTableViewSelections()
            }
        }
        queue.addOperation(op)
    }
    
    override func configure(cell: CheckmarkPeerCell, at indexPath: IndexPath) {
        if isSearching {
            cell.render(result: searchResults[indexPath.section][indexPath.row])
        } else {
            cell.render(receiver: models[indexPath.section][indexPath.row])
        }
    }
    
    override func reloadTableViewSelections() {
        super.reloadTableViewSelections()
        if isSearching {
            enumerateSearchResults { result, indexPath, _ in
                guard selections.contains(result.receiver) else {
                    return
                }
                tableView.selectRow(at: indexPath, animated: false, scrollPosition: .none)
            }
        } else {
            for section in 0..<models.count {
                for indexPath in receiverIndexPathsWhichMatchSelections(of: section) {
                    tableView.selectRow(at: indexPath, animated: false, scrollPosition: .none)
                }
            }
        }
    }
    
    // MARK: - UITableViewDataSource
    override func numberOfSections(in tableView: UITableView) -> Int {
        return isSearching ? searchResults.count : models.count
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return isSearching ? searchResults[section].count : models[section].count
    }
    
    // MARK: - UITableViewDelegate
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let receiver = messageReceiver(at: indexPath)
        selections.append(receiver)
        let indexPath = IndexPath(item: selections.count - 1, section: 0)
        collectionView.insertItems(at: [indexPath])
        if !isSearching {
            var counterSections = Array(0..<numberOfSections(in: tableView))
            counterSections.removeAll(where: { $0 == indexPath.section })
            let indexPaths = counterSections.flatMap(receiverIndexPathsWhichMatchSelections)
            for indexPath in indexPaths {
                tableView.selectRow(at: indexPath, animated: false, scrollPosition: .none)
            }
        }
        setCollectionViewHidden(false, animated: true)
    }
    
    override func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        let receiver = messageReceiver(at: indexPath)
        remove(selection: receiver)
        if !isSearching {
            var counterSections = Array(0..<numberOfSections(in: tableView))
            counterSections.removeAll(where: { $0 == indexPath.section })
            for section in counterSections {
                let enumeratedReceivers = models[section].enumerated()
                if let (row, _) = enumeratedReceivers.first(where: { $1.conversationId == receiver.conversationId }) {
                    let indexPath = IndexPath(row: row, section: section)
                    tableView.deselectRow(at: indexPath, animated: false)
                }
            }
        }
    }
    
}

extension MessageReceiverViewController {
    
    @objc private func send(_ sender: UIBarButtonItem) {
        navigationItem.rightBarButtonItem = .busyIndicator()
        let content = messageContent
        Task { [weak self, client, selections] in
            do {
                let originals: [String: [TranscriptMessage]]
                if case let .messages(items) = content {
                    let ids = items.filter { $0.category.hasSuffix("_TRANSCRIPT") }.map(\.messageId)
                    originals = try await client.readChat { db in
                        var children: [String: [TranscriptMessage]] = [:]
                        for id in ids {
                            children[id] = try db.children(TranscriptMessage.self, id: id)
                        }
                        return children
                    }
                } else {
                    originals = [:]
                }
                let builder = Builder(
                    userID: client.userID,
                    attachments: client.attachments,
                    originals: originals,
                )
                for receiver in selections {
                    let id = receiver.conversationId
                    let expireIn = try await client.conversations.fetchItem(id: id)?.expireIn ?? 0
                    let owner: UserItem?
                    switch receiver.item {
                    case .group:
                        owner = nil
                    case .user(let user):
                        owner = user
                    }
                    let messages = await builder.makeMessages(content: content, to: receiver)
                    for item in messages {
                        try await client.enqueueMessage(
                            item.message,
                            children: item.children,
                            owner: owner,
                            isGroup: owner == nil,
                            silent: false,
                            expireIn: expireIn,
                        )
                    }
                }
                self?.popToConversationWithLastSelection()
            } catch {
                self?.navigationItem.rightBarButtonItem = self?.sendButton
                client.logs.general.error(category: "Forward", message: "\(error)")
                showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
            }
        }
    }
    
}

extension MessageReceiverViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        selections.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: selectedPeerReuseID, for: indexPath) as! SelectedPeerCell
        let receiver = selections[indexPath.row]
        cell.render(receiver: receiver)
        cell.delegate = self
        return cell
    }
    
}

extension MessageReceiverViewController: SelectedItemCellDelegate {
    
    func selectedItemCellDidSelectRemove(_ cell: UICollectionViewCell) {
        guard let indexPath = collectionView.indexPath(for: cell) else {
            return
        }
        let deselected = selections[indexPath.row]
        if isSearching {
            var deselectedIndexPath: IndexPath?
            enumerateSearchResults { result, indexPath, stop in
                if result.receiver == deselected {
                    deselectedIndexPath = indexPath
                    stop = true
                }
            }
            if let indexPath = deselectedIndexPath {
                tableView.deselectRow(at: indexPath, animated: true)
                tableView(tableView, didDeselectRowAt: indexPath)
            } else {
                remove(selection: deselected)
            }
        } else {
            for section in 0..<models.count {
                let members = models[section]
                if let item = members.firstIndex(of: deselected) {
                    let indexPath = IndexPath(item: item, section: section)
                    tableView.deselectRow(at: indexPath, animated: true)
                    tableView(tableView, didDeselectRowAt: indexPath)
                    break
                }
            }
        }
    }
    
}

extension MessageReceiverViewController {
    
    private func messageReceiver(at indexPath: IndexPath) -> MessageReceiver {
        if isSearching {
            return searchResults[indexPath.section][indexPath.row].receiver
        } else {
            return models[indexPath.section][indexPath.row]
        }
    }
    
    private func receiverIndexPathsWhichMatchSelections(of section: Int) -> [IndexPath] {
        assert(!isSearching)
        var indexPaths = [IndexPath]()
        for (row, receiver) in models[section].enumerated() where selections.contains(receiver) {
            indexPaths.append(IndexPath(row: row, section: section))
        }
        return indexPaths
    }
    
    private func popToConversationWithLastSelection() {
        if let receiver = selections.last {
            let vc: ConversationViewController
            switch receiver.item {
            case .group(let conversation):
                vc = ConversationViewController.instance(session: session, conversation: conversation)
            case .user(let user):
                vc = ConversationViewController.instance(session: session, ownerUser: user)
            }
            navigationController?.pushViewController(afterRoot: vc)
        } else {
            navigationController?.popViewController(animated: true)
        }
    }
    
    private func remove(selection: MessageReceiver) {
        if let index = selections.firstIndex(of: selection) {
            selections.remove(at: index)
            let indexPath = IndexPath(item: index, section: 0)
            collectionView.deleteItems(at: [indexPath])
        }
        setCollectionViewHidden(selections.isEmpty, animated: true)
    }
    
}

extension MessageReceiverViewController {
    
    enum MessageContent {
        case message(Message)
        case messages([MessageItem])
        case contact(String)
        case photo(UIImage)
        case text(String)
        case post(String)
        case video(URL)
        case appCard(AppCardData)
        case transcript([MessageItem])
        case transcriptMessage(transcriptId: String, item: MessageItem)
    }
    
    private struct ComposedMessage {
        
        let message: Message
        let children: [TranscriptMessage]?
        
        init?(message: Message?, children: [TranscriptMessage]?) {
            guard let message = message else {
                return nil
            }
            self.message = message
            self.children = children
        }
        
    }
    
    private struct Builder {
        
        let userID: String
        let attachments: AttachmentStorageLocation
        let originals: [String: [TranscriptMessage]]
        
        func makeMessages(content: MessageContent, to receiver: MessageReceiver) async -> [ComposedMessage] {
            switch content {
            case .message(var message):
                message.messageID = UUID().uuidString.lowercased()
                message.conversationID = receiver.conversationId
                message.createdAt = Date().rfc3339String()
                return [ComposedMessage(message: message, children: nil)].compactMap { $0 }
            case .messages(let messages):
                let date = Date()
                return messages.enumerated().compactMap({ index, original -> ComposedMessage? in
                    let interval = TimeInterval(index) / millisecondsPerSecond
                    let createdAt = date.addingTimeInterval(interval).rfc3339String()
                    return makeMessage(message: original, transcriptId: nil, to: receiver, createdAt: createdAt)
                })
            case .post(let text):
                return [makeMessage(post: text, to: receiver.conversationId)]
                    .compactMap { ComposedMessage(message: $0, children: nil) }
            case .contact(let userId):
                return [makeMessage(userId: userId, to: receiver.conversationId)]
                    .compactMap { ComposedMessage(message: $0, children: nil) }
            case .photo(let image):
                return [makeMessage(image: image, to: receiver.conversationId)]
                    .compactMap { ComposedMessage(message: $0, children: nil) }
            case .text(let text):
                return [makeMessage(text: text, to: receiver.conversationId)]
                    .compactMap { ComposedMessage(message: $0, children: nil) }
            case .video(let url):
                return [makeMessage(videoUrl: url, to: receiver.conversationId)]
                    .compactMap { ComposedMessage(message: $0, children: nil) }
            case .appCard(let appCard):
                return [makeMessage(appCard: appCard, to: receiver.conversationId)]
                    .compactMap { ComposedMessage(message: $0, children: nil) }
            case .transcript(let messages):
                return [makeTranscriptMessage(messages: messages, to: receiver.conversationId)]
                    .compactMap { $0 }
            case .transcriptMessage(let transcriptId, let item):
                if let message = makeMessage(message: item, transcriptId: transcriptId, to: receiver, createdAt: Date().rfc3339String()) {
                    return [message]
                } else {
                    return []
                }
            }
        }
        
        // Copy media file in case of deletion or recalling
        private func mediaUrl(from message: MessageItem, transcriptId: String?, with newMessageId: String) -> String? {
            guard let category = AttachmentStorageDirectory(messageCategory: message.category), let mediaFilename = message.mediaUrl else {
                return message.mediaUrl
            }
            
            let fromURL: URL?
            if let transcriptId = transcriptId {
                fromURL = attachments.transcriptFileURL(transcriptID: transcriptId, filename: mediaFilename)
            } else {
                fromURL = attachments.fileURL(for: category, filename: mediaFilename)
            }
            guard let fromURL, FileManager.default.fileExists(atPath: fromURL.path) else {
                return message.mediaUrl
            }
            let filename = newMessageId + "." + fromURL.pathExtension
            guard let toURL = attachments.fileURL(for: category, filename: filename) else {
                return nil
            }
            do {
                try FileManager.default.createDirectory(at: toURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: fromURL, to: toURL)
            } catch {
                return nil
            }
            
            if message.category.hasSuffix("_VIDEO") {
                // Copy video thumbnail
                let source: URL?
                if let transcriptId = transcriptId {
                    source = attachments.transcriptVideoThumbnailURL(transcriptID: transcriptId, videoFilename: mediaFilename)
                } else {
                    source = attachments.videoThumbnailURL(videoFilename: mediaFilename)
                }
                let destination = attachments.fileURL(for: .videos, filename: newMessageId + ExtensionName.jpeg.withDot)
                if let source, let destination {
                    try? FileManager.default.copyItem(at: source, to: destination)
                }
            }
            
            return toURL.lastPathComponent
        }
        
        private func makeMessage(message: MessageItem, transcriptId: String? = nil, to receiver: MessageReceiver, createdAt: String) -> ComposedMessage? {
            var newMessage = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: receiver.conversationId,
                userID: userID,
                category: message.category,
                content: nil,
                createdAt: createdAt,
            )
            let isSignalMessage: Bool
            switch receiver.item {
            case .group:
                isSignalMessage = true
            case .user(let user):
                isSignalMessage = !user.isBot
            }
            if ["_TEXT", "_POST", "_LOCATION"].contains(where: message.category.hasSuffix) || ["APP_CARD"].contains(message.category) {
                newMessage.content = message.content
            } else if message.category.hasSuffix("_IMAGE") {
                newMessage.category = isSignalMessage ? MessageCategory.signalImage.rawValue : MessageCategory.plainImage.rawValue
                newMessage.thumbImage = message.thumbImage
                newMessage.mediaSize = message.mediaSize
                newMessage.mediaWidth = message.mediaWidth
                newMessage.mediaHeight = message.mediaHeight
                newMessage.mediaMimeType = message.mediaMimeType
                newMessage.mediaURL = mediaUrl(from: message, transcriptId: transcriptId, with: newMessage.messageID)
                newMessage.mediaStatus = MediaStatus.pending.rawValue
                newMessage.caption = message.caption
            } else if message.category.hasSuffix("_DATA") {
                newMessage.category = isSignalMessage ? MessageCategory.signalData.rawValue : MessageCategory.plainData.rawValue
                newMessage.name = message.name
                newMessage.mediaSize = message.mediaSize
                newMessage.mediaMimeType = message.mediaMimeType
                newMessage.mediaURL = mediaUrl(from: message, transcriptId: transcriptId, with: newMessage.messageID)
                newMessage.mediaStatus = MediaStatus.pending.rawValue
            } else if message.category.hasSuffix("_AUDIO") {
                newMessage.category = isSignalMessage ? MessageCategory.signalAudio.rawValue : MessageCategory.plainAudio.rawValue
                newMessage.mediaSize = message.mediaSize
                newMessage.mediaMimeType = message.mediaMimeType
                newMessage.mediaURL = mediaUrl(from: message, transcriptId: transcriptId, with: newMessage.messageID)
                newMessage.mediaWaveform = message.mediaWaveform
                newMessage.mediaDuration = message.mediaDuration
                newMessage.mediaStatus = MediaStatus.pending.rawValue
            } else if message.category.hasSuffix("_VIDEO") {
                newMessage.category = isSignalMessage ? MessageCategory.signalVideo.rawValue : MessageCategory.plainVideo.rawValue
                newMessage.thumbImage = message.thumbImage
                newMessage.mediaSize = message.mediaSize
                newMessage.mediaWidth = message.mediaWidth
                newMessage.mediaHeight = message.mediaHeight
                newMessage.mediaMimeType = message.mediaMimeType
                newMessage.mediaURL = mediaUrl(from: message, transcriptId: transcriptId, with: newMessage.messageID)
                newMessage.mediaStatus = MediaStatus.pending.rawValue
                newMessage.mediaDuration = message.mediaDuration
            } else if message.category.hasSuffix("_STICKER") {
                newMessage.mediaURL = message.mediaUrl
                newMessage.stickerID = message.stickerId
                newMessage.mediaStatus = MediaStatus.pending.rawValue
            } else if message.category.hasSuffix("_CONTACT") {
                guard let sharedUserId = message.sharedUserId else {
                    return nil
                }
                newMessage.sharedUserID = sharedUserId
            } else if message.category.hasSuffix("_LIVE"), let width = message.mediaWidth, let height = message.mediaHeight, let mediaUrl = message.mediaUrl, let thumbUrl = message.thumbUrl {
                newMessage.mediaWidth = message.mediaWidth
                newMessage.mediaHeight = message.mediaHeight
                newMessage.mediaURL = message.mediaUrl
                newMessage.thumbURL = message.thumbUrl
                let live = TransferLiveData(width: width, height: height, thumbURL: thumbUrl, url: mediaUrl, isShareable: true)
                let liveData = try! JSONEncoder.default.encode(live)
                newMessage.content = String(data: liveData, encoding: .utf8)
            } else if message.category.hasSuffix("_TRANSCRIPT") {
                let transcriptId = UUID().uuidString.lowercased()
                let children: [TranscriptMessage] = (originals[message.messageId] ?? []).map { original in
                    let mediaUrl: String?
                    if MessageCategory.isMediaCategory(original.category), let sourceFilename = original.mediaURL {
                        do {
                            let extensionName: String
                            if let lastComponent = sourceFilename.components(separatedBy: ".").lazy.last {
                                extensionName = lastComponent
                            } else {
                                extensionName = ""
                            }
                            let destinationFilename = original.messageID + "." + extensionName
                            let source = attachments.transcriptFileURL(transcriptID: message.messageId, filename: sourceFilename)
                            let destination = attachments.transcriptFileURL(transcriptID: transcriptId, filename: destinationFilename)
                            guard let source, let destination else {
                                throw CocoaError(.fileWriteInvalidFileName)
                            }
                            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                            try FileManager.default.copyItem(at: source, to: destination)
                            if original.category.hasSuffix("_VIDEO") {
                                let source = attachments.transcriptVideoThumbnailURL(transcriptID: message.messageId, videoFilename: sourceFilename)
                                let destination = attachments.transcriptVideoThumbnailURL(transcriptID: transcriptId, videoFilename: destinationFilename)
                                if let source, let destination {
                                    try? FileManager.default.copyItem(at: source, to: destination)
                                }
                            }
                            mediaUrl = destinationFilename
                        } catch {
                            mediaUrl = nil
                        }
                    } else {
                        mediaUrl = nil
                    }
                    var child = original
                    child.transcriptID = transcriptId
                    child.mediaURL = mediaUrl
                    return child
                }
                let message = Message(
                    messageID: transcriptId,
                    conversationID: receiver.conversationId,
                    userID: userID,
                    category: message.category,
                    content: message.content,
                    createdAt: Date().rfc3339String(),
                )
                return ComposedMessage(message: message, children: children)
            } else {
                return nil
            }
            
            let hasAttachment = message.category.hasSuffix("_IMAGE")
                || message.category.hasSuffix("_VIDEO")
                || message.category.hasSuffix("_AUDIO")
                || message.category.hasSuffix("_DATA")
            let isAttachmentMetadataReady = message.category.hasPrefix("PLAIN_") || (!message.mediaKey.isNilOrEmpty && !message.mediaDigest.isNilOrEmpty)
            let copyAttachmentMetadata = hasAttachment
                && isAttachmentMetadataReady
                && !message.content.isNilOrEmpty
                && UUID(uuidString: message.content ?? "") == nil
                && newMessage.category == message.category
            if copyAttachmentMetadata {
                newMessage.content = message.content
                newMessage.mediaKey = message.mediaKey
                newMessage.mediaDigest = message.mediaDigest
            }
            
            return ComposedMessage(message: newMessage, children: nil)
        }
        
        private func makeMessage(userId: String, to conversationId: String) -> Message? {
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: userID,
                category: MessageCategory.signalContact.rawValue,
                content: nil,
                createdAt: Date().rfc3339String(),
            )
            message.sharedUserID = userId
            return message
        }
        
        private func makeMessage(appCard: AppCardData, to conversationId: String) -> Message? {
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: userID,
                category: MessageCategory.appCard.rawValue,
                content: nil,
                createdAt: Date().rfc3339String(),
            )
            message.content = try! JSONEncoder().encode(appCard).base64EncodedString()
            return message
        }
        
        private func makeMessage(image: UIImage, to conversationId: String) -> Message? {
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: userID,
                category: MessageCategory.signalImage.rawValue,
                content: nil,
                createdAt: Date().rfc3339String(),
            )
            let filename = message.messageID + ExtensionName.jpeg.withDot
            guard let path = attachments.fileURL(for: .photos, filename: filename) else {
                return nil
            }
            try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard image.saveToFile(path: path), FileManager.default.fileSize(path.path) > 0, image.size.width > 0, image.size.height > 0 else {
                showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                return nil
            }
            message.thumbImage = image.blurHash()
            message.mediaSize = FileManager.default.fileSize(path.path)
            message.mediaWidth = Int(image.size.width)
            message.mediaHeight = Int(image.size.height)
            message.mediaMimeType = "image/jpeg"
            message.mediaURL = filename
            message.mediaStatus = MediaStatus.pending.rawValue
            return message
        }
        
        private func makeMessage(text: String, to conversationId: String) -> Message {
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: userID,
                category: MessageCategory.signalText.rawValue,
                content: nil,
                createdAt: Date().rfc3339String(),
            )
            message.content = text
            return message
        }
        
        private func makeMessage(post: String, to conversationId: String) -> Message {
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: userID,
                category: MessageCategory.signalPost.rawValue,
                content: nil,
                createdAt: Date().rfc3339String(),
            )
            message.content = post
            return message
        }
        
        private func makeMessage(videoUrl: URL, to conversationId: String) -> Message? {
            let asset = AVAsset(url: videoUrl)
            guard asset.duration.isValid, let videoTrack = asset.tracks(withMediaType: .video).first else {
                return nil
            }
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: userID,
                category: MessageCategory.signalVideo.rawValue,
                content: nil,
                createdAt: Date().rfc3339String(),
            )
            if let thumbnail = UIImage(withFirstFrameOfVideoAtURL: videoUrl) {
                guard let thumbnailURL = attachments.videoThumbnailURL(videoFilename: videoUrl.lastPathComponent) else {
                    return nil
                }
                thumbnail.saveToFile(path: thumbnailURL)
                message.thumbImage = thumbnail.blurHash()
            } else {
                return nil
            }
            message.mediaDuration = Int64(asset.duration.seconds * millisecondsPerSecond)
            let size = videoTrack.naturalSize.applying(videoTrack.preferredTransform)
            message.mediaWidth = Int(abs(size.width))
            message.mediaHeight = Int(abs(size.height))
            message.mediaSize = FileManager.default.fileSize(videoUrl.path)
            message.mediaMimeType = FileManager.default.mimeType(ext: videoUrl.pathExtension)
            message.mediaURL = videoUrl.lastPathComponent
            message.mediaStatus = MediaStatus.pending.rawValue
            return message
        }
        
        private func makeTranscriptMessage(messages: [MessageItem], to conversationId: String) -> ComposedMessage? {
            let transcriptId = UUID().uuidString.lowercased()
            let sortedMessageItems = messages.sorted(by: { $0.createdAt < $1.createdAt })
            let children = makeTranscriptChildren(with: transcriptId,
                                                  from: sortedMessageItems)
            let message = Message(
                messageID: transcriptId,
                conversationID: conversationId,
                userID: userID,
                category: MessageCategory.signalTranscript.rawValue,
                content: nil,
                createdAt: Date().rfc3339String(),
            )
            return ComposedMessage(message: message, children: children)
        }
        
        private func makeTranscriptChildren(with transcriptId: String, from messages: [MessageItem]) -> [TranscriptMessage] {
            return messages.compactMap { item -> TranscriptMessage? in
                let mediaUrl: String? = {
                    guard
                        let category = AttachmentStorageDirectory(messageCategory: item.category),
                        let sourceFilename = item.mediaUrl
                    else {
                        return nil
                    }
                    do {
                        let extensionName: String
                        if let lastComponent = sourceFilename.components(separatedBy: ".").lazy.last {
                            extensionName = lastComponent
                        } else {
                            extensionName = ""
                        }
                        let destinationFilename = item.messageId + "." + extensionName
                        let source = attachments.fileURL(for: category, filename: sourceFilename)
                        let destination = attachments.transcriptFileURL(transcriptID: transcriptId, filename: destinationFilename)
                        guard let source, let destination else {
                            throw CocoaError(.fileWriteInvalidFileName)
                        }
                        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try FileManager.default.copyItem(at: source, to: destination)
                        if category == .videos {
                            let source = attachments.videoThumbnailURL(videoFilename: sourceFilename)
                            let destination = attachments.transcriptVideoThumbnailURL(transcriptID: transcriptId, videoFilename: destinationFilename)
                            if let source, let destination {
                                try? FileManager.default.copyItem(at: source, to: destination)
                            }
                        }
                        return destinationFilename
                    } catch {
                        return nil
                    }
                }()
                let thumbImage = UIImage(thumbnailString: item.thumbImage)?.blurHash()
                let child = TranscriptMessage(
                    transcriptID: transcriptId,
                    mediaURL: mediaUrl,
                    thumbImage: thumbImage,
                    item: item,
                )
                return child
            }
        }
        
    }
    
}
