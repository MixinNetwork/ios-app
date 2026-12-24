import MixinClient
import UIKit
import MixinStorage
import AVFoundation
import MixinFoundation
import MessagingEngine

final class ConversationMessageComposer {
    
    let client: MixinClient
    let queue: DispatchQueue
    let conversationId: String
    let isGroup: Bool
    var ownerUser: UserItem?
    var expireIn: Int64
    
    private(set) var opponentApp: App?
    
    private var lastSend: Task<Void, Never>?
    
    init(dataSource: ConversationDataSource, ownerUser: UserItem?) {
        client = dataSource.client
        queue = dataSource.queue
        conversationId = dataSource.conversationId
        isGroup = dataSource.category == .group
        self.ownerUser = ownerUser
        expireIn = dataSource.conversation.expireIn
    }
    
    func loadOpponentApp(userId: String, completion: ((App?) -> Void)?) {
        Task { @MainActor [weak self, client] in
            let app = try? await client.apps.fetch(userID: userId)
            self?.opponentApp = app
            completion?(app)
        }
    }
    
    // Messages are always sent from the main thread. Acquire before dispatching to the queue.
    private func acquireKeepAlive() -> ProcessKeepAliveToken {
        MainActor.assumeIsolated {
            client.acquireMessageCompositionKeepAlive()
        }
    }
    
    // Called on the serial preparation queue. Keep enqueue order even when
    // preparing an attachment or fetching a bot's capabilities suspends.
    // `keepAlive` is acquired when the user sends, otherwise the message is lost if the app
    // enters background before it's enqueued. An early return releases it by deallocation.
    private func submit(
        _ message: Message,
        owner: UserItem?,
        silent: Bool,
        expireIn: Int64,
        keepAlive: ProcessKeepAliveToken,
    ) {
        lastSend = Task { [lastSend, client, isGroup] in
            defer {
                keepAlive.release()
            }
            await lastSend?.value
            do {
                try await client.enqueueMessage(
                    message,
                    children: nil,
                    owner: owner,
                    isGroup: isGroup,
                    silent: silent,
                    expireIn: expireIn,
                )
            } catch {
                guard !MixinClientError.isLifecycleInterruption(error) else {
                    return
                }
                client.logs.general.error(category: "Send", message: "\(error)")
                await MainActor.run {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                }
            }
        }
    }
    
    func sendMessage(
        type: MessageCategory,
        quote: MessageItem?,
        value: Any,
        silentNotification: Bool,
    ) {
        let keepAlive = acquireKeepAlive()
        let ownerUser = self.ownerUser
        let expireIn = self.expireIn
        let createdAt: Date = {
            var date = Date()
            if let quote = quote {
                let quoteDate = quote.createdAt.toUTCDate()
                if quoteDate > date {
                    date = quoteDate.addingTimeInterval(0.001)
                }
            }
            return date
        }()
        var message = Message(
            messageID: UUID().uuidString.lowercased(),
            conversationID: conversationId,
            userID: client.userID,
            category: type.rawValue,
            content: nil,
            createdAt: createdAt.toUTCString(),
        )
        message.quoteMessageID = quote?.messageId
        if type == .signalText || type == .signalPost, let text = value as? String {
            message.content = text
            queue.async { [self] in
                submit(message, owner: ownerUser, silent: silentNotification, expireIn: expireIn, keepAlive: keepAlive)
            }
        } else if type == .signalData, let url = value as? URL {
            queue.async { [self] in
                guard FileManager.default.fileSize(url.path) > 0 else {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                    return
                }
                let fileExtension = url.pathExtension.lowercased()
                try? FileManager.default.createDirectory(at: client.attachments.directoryURL(for: .files), withIntermediateDirectories: true)
                guard let targetUrl = client.attachments.fileURL(for: .files, filename: "\(message.messageID).\(fileExtension)") else {
                    return
                }
                do {
                    try FileManager.default.moveItem(at: url, to: targetUrl)
                } catch {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                    return
                }
                message.name = url.lastPathComponent
                message.mediaSize = FileManager.default.fileSize(targetUrl.path)
                message.mediaMimeType = FileManager.default.mimeType(ext: fileExtension)
                message.mediaURL = targetUrl.lastPathComponent
                message.mediaStatus = MediaStatus.pending.rawValue
                submit(message, owner: ownerUser, silent: false, expireIn: expireIn, keepAlive: keepAlive)
            }
        } else if type == .signalVideo, let url = value as? URL {
            queue.async { [self] in
                let asset = AVAsset(url: url)
                guard asset.duration.isValid, let videoTrack = asset.tracks(withMediaType: .video).first else {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                    return
                }
                if let thumbnail = UIImage(withFirstFrameOfVideoAtURL: url) {
                    guard let thumbnailURL = client.attachments.videoThumbnailURL(videoFilename: url.lastPathComponent) else {
                        return
                    }
                    thumbnail.saveToFile(path: thumbnailURL)
                    message.thumbImage = thumbnail.blurHash()
                } else {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                    return
                }
                message.mediaDuration = Int64(asset.duration.seconds * millisecondsPerSecond)
                let size = videoTrack.naturalSize.applying(videoTrack.preferredTransform)
                message.mediaWidth = Int(abs(size.width))
                message.mediaHeight = Int(abs(size.height))
                message.mediaSize = FileManager.default.fileSize(url.path)
                message.mediaMimeType = FileManager.default.mimeType(ext: url.pathExtension)
                message.mediaURL = url.lastPathComponent
                message.mediaStatus = MediaStatus.pending.rawValue
                submit(message, owner: ownerUser, silent: false, expireIn: expireIn, keepAlive: keepAlive)
            }
        } else if type == .signalAudio, let value = value as? (tempUrl: URL, metadata: AudioMetadata) {
            queue.async { [self] in
                guard FileManager.default.fileSize(value.tempUrl.path) > 0 else {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                    return
                }
                try? FileManager.default.createDirectory(at: client.attachments.directoryURL(for: .audios), withIntermediateDirectories: true)
                guard let url = client.attachments.fileURL(for: .audios, filename: message.messageID + ExtensionName.ogg.withDot) else {
                    return
                }
                do {
                    try FileManager.default.moveItem(at: value.tempUrl, to: url)
                    message.mediaSize = FileManager.default.fileSize(url.path)
                    message.mediaMimeType = FileManager.default.mimeType(ext: url.pathExtension)
                    message.mediaURL = url.lastPathComponent
                    message.mediaStatus = MediaStatus.pending.rawValue
                    message.mediaWaveform = value.metadata.waveform
                    message.mediaDuration = Int64(value.metadata.duration)
                    submit(message, owner: ownerUser, silent: false, expireIn: expireIn, keepAlive: keepAlive)
                } catch {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                }
            }
        } else if type == .signalSticker, let sticker = value as? StickerItem {
            message.mediaStatus = MediaStatus.pending.rawValue
            message.mediaURL = sticker.assetURL
            message.stickerID = sticker.stickerID
            queue.async { [self] in
                submit(message, owner: ownerUser, silent: false, expireIn: expireIn, keepAlive: keepAlive)
            }
        }
    }
    
    func sendContacts(_ ids: [String], quoteID: String?, completion: @escaping () -> Void) {
        let contacts = ids.map { id in
            (id: id, keepAlive: acquireKeepAlive())
        }
        queue.async { [self, ownerUser, expireIn] in
            for (index, (id, keepAlive)) in contacts.enumerated() {
                var message = Message(
                    messageID: UUID().uuidString.lowercased(),
                    conversationID: conversationId,
                    userID: client.userID,
                    category: MessageCategory.signalContact.rawValue,
                    content: nil,
                    createdAt: Date().toUTCString(),
                )
                message.sharedUserID = id
                message.quoteMessageID = index == 0 ? quoteID : nil
                submit(message, owner: ownerUser, silent: false, expireIn: expireIn, keepAlive: keepAlive)
            }
            DispatchQueue.main.async(execute: completion)
        }
    }
    
    func sendLocation(_ content: String, quoteID: String?) {
        let keepAlive = acquireKeepAlive()
        queue.async { [self, ownerUser, expireIn] in
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: client.userID,
                category: MessageCategory.signalLocation.rawValue,
                content: nil,
                createdAt: Date().toUTCString(),
            )
            message.content = content
            message.quoteMessageID = quoteID
            submit(message, owner: ownerUser, silent: false, expireIn: expireIn, keepAlive: keepAlive)
        }
    }
    
    func send(image: GiphyImage, thumbnail: UIImage?) {
        let keepAlive = acquireKeepAlive()
        let conversationId = self.conversationId
        let ownerUser = self.ownerUser
        let expireIn = self.expireIn
        queue.async { [self] in
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: client.userID,
                category: MessageCategory.signalImage.rawValue,
                content: nil,
                createdAt: Date().toUTCString(),
            )
            message.mediaStatus = MediaStatus.pending.rawValue
            message.mediaURL = image.fullsizedUrl.absoluteString
            message.mediaWidth = image.size.width
            message.mediaHeight = image.size.height
            if let thumbnail = thumbnail {
                message.thumbImage = thumbnail.blurHash()
            }
            message.mediaMimeType = "image/gif"
            submit(message, owner: ownerUser, silent: false, expireIn: expireIn, keepAlive: keepAlive)
        }
    }
    
    func send(image: UIImage, quoteMessageId: String?) {
        let keepAlive = acquireKeepAlive()
        let conversationId = self.conversationId
        let ownerUser = self.ownerUser
        let expireIn = self.expireIn
        queue.async { [self] in
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: client.userID,
                category: MessageCategory.signalImage.rawValue,
                content: nil,
                createdAt: Date().toUTCString(),
            )
            try? FileManager.default.createDirectory(at: client.attachments.directoryURL(for: .photos), withIntermediateDirectories: true)
            guard let url = client.attachments.fileURL(for: .photos, filename: message.messageID + ExtensionName.jpeg.withDot) else {
                return
            }
            guard image.saveToFile(path: url) else {
                return
            }
            let thumbnail = image.imageByScaling(to: .blurHashThumbnail) ?? image
            message.mediaStatus = MediaStatus.pending.rawValue
            message.mediaURL = url.lastPathComponent
            message.mediaWidth = Int(image.size.width)
            message.mediaHeight = Int(image.size.height)
            message.quoteMessageID = quoteMessageId
            message.thumbImage = thumbnail.blurHash()
            message.mediaMimeType = "image/jpeg"
            submit(message, owner: ownerUser, silent: false, expireIn: expireIn, keepAlive: keepAlive)
        }
    }
    
    func moveAndSendVideo(at source: URL, quoteMessageId: String?) {
        let keepAlive = acquireKeepAlive()
        let conversationId = self.conversationId
        let ownerUser = self.ownerUser
        let expireIn = self.expireIn
        queue.async { [self] in
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: client.userID,
                category: MessageCategory.signalVideo.rawValue,
                content: nil,
                createdAt: Date().toUTCString(),
            )
            try? FileManager.default.createDirectory(at: client.attachments.directoryURL(for: .videos), withIntermediateDirectories: true)
            guard let url = client.attachments.fileURL(for: .videos, filename: message.messageID + "." + source.pathExtension) else {
                return
            }
            do {
                try FileManager.default.moveItem(at: source, to: url)
                let asset = AVAsset(url: url)
                guard asset.duration.isValid, let videoTrack = asset.tracks(withMediaType: .video).first else {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                    return
                }
                if let thumbnail = UIImage(withFirstFrameOfVideoAtURL: url) {
                    guard let thumbnailURL = client.attachments.videoThumbnailURL(videoFilename: url.lastPathComponent) else {
                        return
                    }
                    thumbnail.saveToFile(path: thumbnailURL)
                    let blurHashThumbnail = thumbnail.imageByScaling(to: .blurHashThumbnail) ?? thumbnail
                    message.thumbImage = blurHashThumbnail.blurHash()
                } else {
                    showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
                    return
                }
                message.mediaDuration = Int64(asset.duration.seconds * millisecondsPerSecond)
                let size = videoTrack.naturalSize.applying(videoTrack.preferredTransform)
                message.mediaWidth = Int(abs(size.width))
                message.mediaHeight = Int(abs(size.height))
                message.mediaSize = FileManager.default.fileSize(url.path)
                message.mediaMimeType = FileManager.default.mimeType(ext: url.pathExtension)
                message.mediaURL = url.lastPathComponent
                message.mediaStatus = MediaStatus.pending.rawValue
                message.quoteMessageID = quoteMessageId
                submit(message, owner: ownerUser, silent: false, expireIn: expireIn, keepAlive: keepAlive)
            } catch {
                showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
            }
        }
    }
    
    func moveAndSendGifImage(at source: URL, image: UIImage, quoteMessageId: String?) {
        let keepAlive = acquireKeepAlive()
        let conversationId = self.conversationId
        let ownerUser = self.ownerUser
        let expireIn = self.expireIn
        queue.async { [self] in
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: conversationId,
                userID: client.userID,
                category: MessageCategory.signalImage.rawValue,
                content: nil,
                createdAt: Date().toUTCString(),
            )
            let filename = message.messageID + ".gif"
            try? FileManager.default.createDirectory(at: client.attachments.directoryURL(for: .photos), withIntermediateDirectories: true)
            guard let url = client.attachments.fileURL(for: .photos, filename: filename) else {
                return
            }
            do {
                try FileManager.default.moveItem(at: source, to: url)
                let thumbnail = image.imageByScaling(to: .blurHashThumbnail) ?? image
                message.mediaStatus = MediaStatus.pending.rawValue
                message.mediaURL = filename
                message.mediaWidth = Int(image.size.width * image.scale)
                message.mediaHeight = Int(image.size.height * image.scale)
                message.thumbImage = thumbnail.blurHash()
                message.mediaMimeType = "image/gif"
                submit(message, owner: ownerUser, silent: false, expireIn: expireIn, keepAlive: keepAlive)
            } catch {
                showAutoHiddenHud(style: .error, text: R.string.localizable.operation_failed())
            }
        }
    }
    
}
