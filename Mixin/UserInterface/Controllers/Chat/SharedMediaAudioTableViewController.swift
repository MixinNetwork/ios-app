import MixinClient
import UIKit

class SharedMediaAudioTableViewController: SharedMediaTableViewController {
    
    typealias ItemType = SharedMediaAudio
    
    override var conversationId: String! {
        didSet {
            dataSource.conversationId = conversationId
        }
    }
    
    private lazy var dataSource = SharedMediaDataSource<ItemType, SharedMediaGroupedByDateCategorizer<ItemType>>(client: client)
    private let chatPlayer: AudioMessagePlayingManager
    private let playingManager: SharedMediaAudioMessagePlayingManager
    
    private var playingIndexPath: IndexPath?
    
    init(client: MixinClient, chatPlayer: AudioMessagePlayingManager) {
        self.chatPlayer = chatPlayer
        self.playingManager = SharedMediaAudioMessagePlayingManager(client: client)
        super.init(client: client)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        playingManager.delegate = self
        tableView.register(R.nib.sharedMediaAudioCell)
        tableView.dataSource = self
        tableView.delegate = self
        dataSource.setDelegate(self)
        dataSource.reload()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(audioMessagePlayingManagerWillPlayNext(_:)),
                                               name: AudioMessagePlayingManager.willPlayNextNotification,
                                               object: playingManager)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(audioMessagePlayingManagerWillPlayPrevious(_:)),
                                               name: AudioMessagePlayingManager.willPlayPreviousNotification,
                                               object: playingManager)
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        playingManager.stop()
    }
    
    @objc func audioMessagePlayingManagerWillPlayNext(_ notification: Notification) {
        playingIndexPath?.row += 1
        DispatchQueue.main.async { [weak self] in
            self?.markPlayingViewModelAndCellAsRead()
        }
    }
    
    @objc func audioMessagePlayingManagerWillPlayPrevious(_ notification: Notification) {
        playingIndexPath?.row -= 1
        DispatchQueue.main.async { [weak self] in
            self?.markPlayingViewModelAndCellAsRead()
        }
    }
    
    private func markPlayingViewModelAndCellAsRead() {
        guard let indexPath = playingIndexPath else {
            return
        }
        dataSource.item(at: indexPath)?.mediaStatus = .read
        if let cell = tableView.cellForRow(at: indexPath) as? SharedMediaAudioCell {
            cell.updateUnreadStyle()
        }
    }
    
}

extension SharedMediaAudioTableViewController: SharedMediaDataSourceDelegate {
    
    func sharedMediaDataSource(_ dataSource: AnyObject, itemsForConversationId conversationId: String, location: ItemType?, count: Int) async -> [ItemType] {
        let client = self.dataSource.client
        let anchorID = location?.messageId
        let messages = (try? await client.messages.fetchItems(
            conversationID: conversationId,
            anchorID: anchorID,
            older: true,
            limit: count,
            categories: ["SIGNAL_AUDIO", "PLAIN_AUDIO", "ENCRYPTED_AUDIO"],
        ))?.reversed() ?? []
        return messages.map { SharedMediaAudio(message: $0, userID: client.userID) }
    }
    
    func sharedMediaDataSource(_ dataSource: AnyObject, itemForMessageId messageId: String) async -> ItemType? {
        let client = self.dataSource.client
        if let msg = try? await client.messages.fetchItem(id: messageId) {
            return SharedMediaAudio(message: msg, userID: client.userID)
        } else {
            return nil
        }
    }
    
    func sharedMediaDataSourceDidReload(_ dataSource: AnyObject) {
        tableView.reloadData()
        tableView.checkEmpty(dataCount: self.dataSource.numberOfSections,
                             text: R.string.localizable.no_audio(),
                             photo: R.image.emptyIndicator.ic_shared_audio()!)
    }
    
    func sharedMediaDataSource(_ dataSource: AnyObject, didUpdateItemAt indexPath: IndexPath) {
        tableView.reloadRows(at: [indexPath], with: .automatic)
    }
    
    func sharedMediaDataSource(_ dataSource: AnyObject, didRemoveItemAt indexPath: IndexPath) {
        if self.dataSource.numberOfItems(in: indexPath.section) == 1 {
            tableView.deleteSections(IndexSet(integer: indexPath.section), with: .automatic)
        } else {
            tableView.deleteRows(at: [indexPath], with: .automatic)
        }
    }
    
}

extension SharedMediaAudioTableViewController: UITableViewDataSource {
    
    func numberOfSections(in tableView: UITableView) -> Int {
        return dataSource.numberOfSections
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return dataSource.numberOfItems(in: section)
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: R.reuseIdentifier.shared_media_audio, for: indexPath)!
        if let item = dataSource.item(at: indexPath) {
            cell.render(audio: item)
        }
        cell.playingManager = playingManager
        return cell
    }
    
}

extension SharedMediaAudioTableViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        dataSource.loadMoreEarlierItemsIfNeeded(location: indexPath)
        guard let cell = cell as? AudioCell, let item = dataSource.item(at: indexPath) else {
            return
        }
        playingManager.register(cell: cell, forMessageId: item.messageId)
        if let cell = cell as? SharedMediaAudioCell {
            cell.transferObservation = nil
            guard item.mediaStatus == .pending || item.mediaStatus == .canceled else {
                return
            }
            let request = AttachmentTransferRequest(message: item.message, transcriptID: nil, userID: client.userID)
            cell.transferObservation = client.attachmentTransfers.observe(
                request,
                automatic: false,
            ) { [weak cell, id = item.messageId] state in
                switch state {
                case let .downloading(progress), let .uploading(progress):
                    cell?.updateDownloadProgress(messageID: id, progress: progress)
                default:
                    break
                }
            }
        }
    }
    
    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        (cell as? SharedMediaAudioCell)?.transferObservation = nil
        guard let cell = cell as? AudioCell, let item = dataSource.item(at: indexPath) else {
            return
        }
        playingManager.unregister(cell: cell, forMessageId: item.messageId)
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: headerReuseId) as! SharedMediaTableHeaderView
        view.label.text = dataSource.title(of: section)
        return view
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard let item = dataSource.item(at: indexPath) else {
            return
        }
        if chatPlayer.player?.status == .playing {
            chatPlayer.pause()
        }
        if playingManager.playingMessage?.messageId == item.messageId, playingManager.player?.status == .playing {
            playingIndexPath = nil
            playingManager.pause()
        } else {
            playingIndexPath = indexPath
            playingManager.play(message: item.message)
            item.mediaStatus = .read
            (tableView.cellForRow(at: indexPath) as? SharedMediaAudioCell)?.updateUnreadStyle()
        }
    }
    
}

extension SharedMediaAudioTableViewController: SharedMediaAudioMessagePlayingManagerDelegate {
    
    func sharedMediaAudioMessagePlayingManager(_ manager: SharedMediaAudioMessagePlayingManager, playableMessageNextTo message: MessageItem) -> MessageItem? {
        guard var indexPath = playingIndexPath else {
            return nil
        }
        indexPath.row += 1
        return dataSource.item(at: indexPath)?.message
    }
    
    func sharedMediaAudioMessagePlayingManager(_ manager: SharedMediaAudioMessagePlayingManager, playableMessagePreviousTo message: MessageItem) -> MessageItem? {
        guard var indexPath = playingIndexPath else {
            return nil
        }
        indexPath.row -= 1
        return dataSource.item(at: indexPath)?.message
    }
    
}
