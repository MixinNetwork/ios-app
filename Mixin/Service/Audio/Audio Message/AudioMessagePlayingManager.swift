import AVFoundation
import MessagingEngine
import MixinClient
import UIKit

@MainActor
class AudioMessagePlayingManager: NSObject, AudioSessionClient {
    
    struct WeakCellBox {
        weak var cell: AudioCell?
    }
    
    static let willPlayNextNotification = Notification.Name("one.mixin.messenger.AudioMessagePlayingManager.willPlayNext")
    static let willPlayPreviousNotification = Notification.Name("one.mixin.messenger.AudioMessagePlayingManager.willPlayPrevious")
    static let conversationIdUserInfoKey = "conversation_id"
    static let messageIdUserInfoKey = "message_id"
    
    let client: MixinClient
    
    private(set) var player: OggOpusPlayer?
    private(set) var playingMessage: MessageItem?
    
    var pausePlayingWhenAppEntersBackground: Bool {
        true
    }
    
    var transcriptID: String? {
        nil
    }
    
    private let queue = DispatchQueue(label: "one.mixin.messenger.AudioMessagePlayingManager")
    
    private var eventTask: Task<Void, Never>?
    private var preloadTask: Task<Void, Never>?
    private var nextMessageTask: Task<Void, Never>?
    private var isInvalidated = false
    // Changes on every play, pause and stop. A pending activation starts playback only if it's unchanged.
    private var playbackRequestID: UInt = 0
    private var cells = [String: WeakCellBox]()
    private var displayAwakeningToken: DisplayAwakener.Token?
    
    init(client: MixinClient) {
        self.client = client
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidEnterBackgroundNotification(_:)),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil,
        )
    }
    
    isolated deinit {
        eventTask?.cancel()
        preloadTask?.cancel()
        nextMessageTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
    
    func invalidate() {
        guard !isInvalidated else {
            return
        }
        isInvalidated = true
        eventTask?.cancel()
        eventTask = nil
        NotificationCenter.default.removeObserver(self)
        stop()
        cells.removeAll()
    }
    
    func play(message: MessageItem) {
        guard !isInvalidated, let url = message.audioFileURL(in: client.attachments, transcriptID: transcriptID) else {
            return
        }
        if eventTask == nil {
            eventTask = Task { [weak self, client] in
                for await event in await client.events() {
                    guard !Task.isCancelled else {
                        return
                    }
                    self?.willRecallMessage(event)
                }
                // Page-owned players also stop when their client's event stream ends at sign-out.
                if !Task.isCancelled {
                    self?.invalidate()
                }
            }
        }
        nextMessageTask?.cancel()
        playbackRequestID &+= 1
        let resuming = message.messageId == playingMessage?.messageId && player != nil
        if !resuming {
            preloadTask?.cancel()
            if let previous = playingMessage {
                cells[previous.messageId]?.cell?.style = .stopped
            }
            playingMessage = nil
            player?.stop()
            player = nil
            playingMessage = message
            if message.shouldMarkAudioRead(userID: client.userID, transcriptID: transcriptID) {
                client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [client, id = message.messageId] in
                    try await client.withMessaging { engine in
                        try await engine.markAudioRead(messageID: id)
                    }
                }
            }
        }
        cells[message.messageId]?.cell?.style = .playing
        
        // Keep audio session activation off the main thread. Only the current request may start playback.
        queue.async { [self, requestID = playbackRequestID] in
            do {
                try AudioSession.shared.activate(client: self) { session in
                    try session.setCategory(.playback, mode: .default, options: [])
                }
            } catch {
                DispatchQueue.main.async {
                    if self.playbackRequestID == requestID {
                        self.stop()
                    }
                }
                return
            }
            DispatchQueue.main.async {
                guard self.playbackRequestID == requestID, let current = self.playingMessage else {
                    return
                }
                if let player = self.player {
                    player.play()
                    return
                }
                do {
                    let player = try OggOpusPlayer(path: url.path)
                    player.onStatusChanged = { [weak self] player in
                        self?.handleStatusChange(player: player)
                    }
                    self.player = player
                    player.play()
                } catch {
                    self.stop()
                    return
                }
                self.preloadTask = Task { [weak self] in
                    do {
                        try Task.checkCancellation()
                        guard let self, let id = try await self.attachmentToPreload(nextTo: current) else {
                            return
                        }
                        try Task.checkCancellation()
                        try await self.client.attachmentTransfers.startDownload(id, priority: .automatic)
                    } catch {
                        if !MixinClientError.isLifecycleInterruption(error) {
                            self?.client.logs.general.error(category: "Audio", message: String(describing: error))
                        }
                    }
                }
            }
        }
    }
    
    func pause() {
        guard let playingMessage = playingMessage else {
            return
        }
        guard let player, player.status != .stopped else {
            // Playback has not started, or has ended and the next message is being looked up.
            // There's no position to resume from.
            stop()
            return
        }
        playbackRequestID &+= 1
        cells[playingMessage.messageId]?.cell?.style = .paused
        player.pause()
    }
    
    func stop() {
        playbackRequestID &+= 1
        nextMessageTask?.cancel()
        nextMessageTask = nil
        preloadTask?.cancel()
        preloadTask = nil
        guard let message = playingMessage else {
            return
        }
        cells[message.messageId]?.cell?.style = .stopped
        playingMessage = nil
        player?.stop()
        player = nil
        // Serialize teardown with any activation still pending on this queue.
        queue.async { [self] in
            try? AudioSession.shared.deactivate(client: self, notifyOthersOnDeactivation: true)
        }
    }
    
    func register(cell: AudioCell, forMessageId messageId: String) {
        cells[messageId] = WeakCellBox(cell: cell)
        if messageId == playingMessage?.messageId, let player = player {
            switch player.status {
            case .playing:
                cell.style = .playing
            case .paused:
                cell.style = .paused
            case .stopped:
                cell.style = .stopped
            }
        } else {
            cell.style = .stopped
        }
    }
    
    func unregister(cell: AudioCell, forMessageId messageId: String) {
        if let registered = cells[messageId]?.cell, cell == registered {
            cells[messageId] = nil
        }
    }
    
    func playableMessage(nextTo message: MessageItem) async -> MessageItem? {
        guard let next = try? await nextAudioMessage(after: message),
              next.mediaUrl != nil, next.isAudioReadyForPlayback else {
            return nil
        }
        return next
    }
    
    func attachmentToPreload(nextTo message: MessageItem) async throws -> AttachmentID? {
        guard let next = try await nextAudioMessage(after: message), !next.isAudioReadyForPlayback else {
            return nil
        }
        return AttachmentID(transcriptID: nil, messageID: next.messageId)
    }
    
    private func nextAudioMessage(after message: MessageItem) async throws -> MessageItem? {
        // A non-audio message breaks continuous playback. Do not filter by category in SQL.
        let next = try await client.messages.fetchItems(
            conversationID: message.conversationId,
            anchorID: message.messageId,
            older: false,
            limit: 1,
            categories: [],
        ).first
        guard let next, next.category.hasSuffix("_AUDIO") else {
            return nil
        }
        return next
    }
    
    @objc func appDidEnterBackgroundNotification(_ notification: Notification) {
        if pausePlayingWhenAppEntersBackground {
            pause()
        }
    }
    
    private func willRecallMessage(_ event: MessagingEvent) {
        guard let id = playingMessage?.messageId else {
            return
        }
        switch event {
        case .messageRecalled(id, _, _):
            stop()
        case let .messagesExpired(_, ids) where ids.contains(id),
             let .messagesDeleted(_, ids) where ids.contains(id):
            stop()
        default:
            break
        }
    }
    
    func handleStatusChange(player: OggOpusPlayer) {
        if let token = displayAwakeningToken {
            DisplayAwakener.shared.release(token: token)
            displayAwakeningToken = nil
        }
        if player.status == .playing {
            displayAwakeningToken = DisplayAwakener.shared.retain()
        }
        if player.status == .stopped, let playingMessage = playingMessage {
            cells[playingMessage.messageId]?.cell?.style = .stopped
            nextMessageTask?.cancel()
            nextMessageTask = Task { @MainActor in
                let next = await self.playableMessage(nextTo: playingMessage)
                guard !Task.isCancelled, self.playingMessage === playingMessage, self.player === player else {
                    return
                }
                if let next {
                    let userInfo = [
                        AudioMessagePlayingManager.conversationIdUserInfoKey: next.conversationId,
                        AudioMessagePlayingManager.messageIdUserInfoKey: next.messageId,
                    ]
                    NotificationCenter.default.post(name: Self.willPlayNextNotification, object: self, userInfo: userInfo)
                    self.play(message: next)
                } else {
                    self.stop()
                }
            }
        }
    }
    
    // MARK: - AudioSessionClient
    nonisolated var priority: AudioSessionClientPriority {
        .playback
    }
    
    nonisolated func audioSessionDidBeganInterruption(
        _ audioSession: AudioSession,
        reason: AudioSession.InterruptionReason,
    ) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                handleInterruption(reason: reason)
            }
        } else {
            DispatchQueue.main.async {
                self.handleInterruption(reason: reason)
            }
        }
    }
    
    func handleInterruption(reason: AudioSession.InterruptionReason) {
        pause()
    }
    
    nonisolated func audioSession(
        _ audioSession: AudioSession,
        didChangeRouteFrom previousRoute: AVAudioSessionRouteDescription,
        reason: AVAudioSession.RouteChangeReason,
    ) {
        let previousOutput = previousRoute.outputs.first
        let output = audioSession.avAudioSession.currentRoute.outputs.first
        if previousOutput?.portType == .headphones, output?.portType != .headphones {
            DispatchQueue.main.async { self.pause() }
            return
        }
        switch reason {
        case .override, .newDeviceAvailable, .routeConfigurationChange:
            break
        case .categoryChange:
            let newCategory = audioSession.avAudioSession.category
            let canContinue = newCategory == .playback || newCategory == .playAndRecord
            if !canContinue {
                DispatchQueue.main.async { self.pause() }
            }
        case .unknown, .oldDeviceUnavailable, .wakeFromSleep, .noSuitableRouteForCategory:
            DispatchQueue.main.async { self.pause() }
        @unknown default:
            DispatchQueue.main.async { self.pause() }
        }
    }
    
    nonisolated func audioSessionMediaServicesWereReset(_ audioSession: AudioSession) {
        DispatchQueue.main.async {
            // Stop before releasing the player, so the status change also cleans up display awakening and playing info.
            self.stop()
        }
    }
    
}
