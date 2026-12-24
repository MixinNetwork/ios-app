import Foundation
import CommonCrypto
import GRDB
import MixinClient

final class DeviceTransferServerDataSource {
    
    private let limit = 100
    private let fileChunkSize = 600000 * kCCBlockSizeAES128 // About 9.1 MiB
    private let client: MixinClient
    private let key: DeviceTransferKey
    private let remotePlatform: DeviceTransferPlatform
    private let fileContentBuffer: UnsafeMutablePointer<UInt8>
    
    private var storageError: (any Error)?
    
    init(
        client: MixinClient,
        key: DeviceTransferKey,
        remotePlatform: DeviceTransferPlatform,
    ) {
        self.client = client
        self.key = key
        self.remotePlatform = remotePlatform
        self.fileContentBuffer = .allocate(capacity: fileChunkSize)
    }
    
    deinit {
        fileContentBuffer.deallocate()
    }
    
}

// MARK: - Data Count
extension DeviceTransferServerDataSource {
    
    func totalCount() -> Int {
        assert(!Thread.isMainThread)
        let messagesCount = blocking(client) { try await $0.deviceTransferRowCount(table: "messages") } ?? 0
        let attachmentsCount = attachmentsCount(attachments: client.attachments)
        let tables = [
            "conversations",
            "participants",
            "users",
            "apps",
            "assets",
            "tokens",
            "snapshots",
            "safe_snapshots",
            "stickers",
            "pin_messages",
            "transcript_messages",
            "message_mentions",
            "expired_messages",
        ]
        var total = messagesCount + attachmentsCount
        for table in tables {
            total += blocking(client) { try await $0.deviceTransferRowCount(table: table) } ?? 0
        }
        client.logs.general.info(category: "DeviceTransferServerDataSource", message: "Total: \(total), Messages: \(messagesCount), attachments: \(attachmentsCount)")
        return total
    }
    
    private final class Box<T>: @unchecked Sendable {
        var value: T?
        var error: (any Error)?
    }
    
    private func blocking<T: Sendable>(
        _ client: MixinClient,
        _ operation: @Sendable @escaping (MixinClient) async throws -> T,
    ) -> T? {
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box<T>()
        Task.detached {
            do {
                box.value = try await operation(client)
            } catch {
                client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to read database: \(error)")
                box.error = error
            }
            semaphore.signal()
        }
        semaphore.wait()
        if let error = box.error, DeviceTransferError.isStorageUnavailable(error) {
            storageError = error
        }
        return box.value
    }
    
    private func attachmentsCount(attachments: AttachmentStorageLocation) -> Int {
        let folders = AttachmentStorageDirectory.allCases.map(\.rawValue) + ["Transcript"]
        let count = folders.reduce(0) { previousCount, folder in
            let folderURL = attachments.chatDirectoryURL.appendingPathComponent(folder)
            let count = validFileCount(in: folderURL)
            return previousCount + count
        }
        return count
    }
    
    private func validFileCount(in url: URL) -> Int {
        var count = 0
        guard let fileEnumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return 0
        }
        for case let fileURL as URL in fileEnumerator {
            if url.lastPathComponent == AttachmentStorageDirectory.videos.rawValue, fileURL.lastPathComponent.contains(ExtensionName.jpeg.withDot) {
                // Skip video thumbnails
                continue
            }
            do {
                let resourceValues = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
                if let isRegularFile = resourceValues.isRegularFile, isRegularFile {
                    count += 1
                }
            } catch {
                client.logs.general.info(category: "DeviceTransferServerDataSource", message: "Failed to get file path: \(error)")
            }
        }
        return count
    }
    
}

// MARK: - Items
extension DeviceTransferServerDataSource {
    
    private struct Location {
        let type: DeviceTransferRecordType
        let primaryID: String?
        let secondaryID: String?
    }
    
    private struct TransferItem {
        
        struct Attachment {
            let messageID: String
            let url: URL
        }
        
        let rawItem: Codable
        let outputData: Data
        let attachment: Attachment?
        
        init?(rawItem: Codable, outputData: Data?, attachment: Attachment?) {
            guard let outputData else {
                return nil
            }
            self.rawItem = rawItem
            self.outputData = outputData
            self.attachment = attachment
        }
        
    }
    
    // Only throw fatal errors, like encryption failure or unavailable storage
    func enumerateItems(using block: (_ data: Data, _ stop: inout Bool) -> Void) throws {
        var nextLocation: Location? = Location(type: .allCases[0], primaryID: nil, secondaryID: nil)
        var recordCount = 0
        var fileCount = 0
        while let location = nextLocation {
            let (databaseItemCount, transferItems, nextPrimaryID, nextSecondaryID) = items(on: location)
            if let storageError {
                throw DeviceTransferError.storageUnavailable(storageError)
            }
            if transferItems.isEmpty {
                client.logs.general.info(category: "DeviceTransferServerDataSource", message: "\(location.type) is empty")
            }
            recordCount += transferItems.count
            for item in transferItems {
                var stop = false
                block(item.outputData, &stop)
                if stop {
                    return
                }
                if let attachment = item.attachment {
                    if try readAttachment(attachment, using: block) {
                        fileCount += 1
                    }
                }
            }
            if databaseItemCount < limit {
                if let nextType = DeviceTransferRecordType.allCases.element(after: location.type) {
                    nextLocation = Location(type: nextType, primaryID: nil, secondaryID: nil)
                } else {
                    nextLocation = nil
                }
                client.logs.general.info(category: "DeviceTransferServerDataSource", message: "Send \(location.type) \(recordCount)")
                recordCount = 0
            } else {
                nextLocation = Location(type: location.type, primaryID: nextPrimaryID, secondaryID: nextSecondaryID)
            }
        }
        client.logs.general.info(category: "DeviceTransferServerDataSource", message: "Send file \(fileCount)")
    }
    
    private func items(on location: Location) -> (databaseItemCount: Int, items: [TransferItem], nextPrimaryID: String?, nextSecondaryID: String?) {
        let transferItems: [TransferItem]
        let nextPrimaryID: String?
        let nextSecondaryID: String?
        let databaseItemCount: Int
        let attachments = client.attachments
        switch location.type {
        case .conversation:
            let conversations: [Conversation] = blocking(client) {
                try await $0.deviceTransferRecords(table: "conversations", idColumn: "conversation_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = conversations.count
            nextPrimaryID = conversations.last?.conversationID
            nextSecondaryID = nil
            transferItems = conversations.compactMap { conversation in
                let deviceTransferConversation = DeviceTransferConversation(conversation: conversation, to: remotePlatform)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferConversation, key: key)
                    return TransferItem(rawItem: conversation, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .participant:
            let participants: [Participant] = blocking(client) {
                try await $0.deviceTransferRecords(table: "participants", primaryIDColumn: "conversation_id", secondaryIDColumn: "user_id", limit: self.limit, after: location.primaryID, secondaryID: location.secondaryID)
            } ?? []
            databaseItemCount = participants.count
            nextPrimaryID = participants.last?.conversationID
            nextSecondaryID = participants.last?.userID
            transferItems = participants.compactMap { participant in
                let deviceTransferParticipant = DeviceTransferParticipant(participant: participant)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferParticipant, key: key)
                    return TransferItem(rawItem: participant, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .user:
            let users: [User] = blocking(client) {
                try await $0.deviceTransferRecords(table: "users", idColumn: "user_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = users.count
            nextPrimaryID = users.last?.userID
            nextSecondaryID = nil
            transferItems = users.compactMap { user in
                let deviceTransferUser = DeviceTransferUser(user: user)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferUser, key: key)
                    return TransferItem(rawItem: user, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .app:
            let apps: [App] = blocking(client) {
                try await $0.deviceTransferRecords(table: "apps", idColumn: "app_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = apps.count
            nextPrimaryID = apps.last?.appId
            nextSecondaryID = nil
            transferItems = apps.compactMap { app in
                let deviceTransferApp = DeviceTransferApp(app: app)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferApp, key: key)
                    return TransferItem(rawItem: app, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .asset:
            let assets: [Asset] = blocking(client) {
                try await $0.deviceTransferRecords(table: "assets", idColumn: "asset_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = assets.count
            nextPrimaryID = assets.last?.assetId
            nextSecondaryID = nil
            transferItems = assets.compactMap { asset in
                let deviceTransferAsset = DeviceTransferAsset(asset: asset)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferAsset, key: key)
                    return TransferItem(rawItem: asset, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .token:
            let tokens: [MixinToken] = blocking(client) {
                try await $0.deviceTransferRecords(table: "tokens", idColumn: "asset_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = tokens.count
            nextPrimaryID = tokens.last?.assetID
            nextSecondaryID = nil
            transferItems = tokens.compactMap { token in
                let deviceTransferToken = DeviceTransferToken(token: token)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferToken, key: key)
                    return TransferItem(rawItem: token, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .snapshot:
            let snapshots: [DeviceTransferSnapshot] = blocking(client) {
                try await $0.deviceTransferRecords(table: "snapshots", idColumn: "snapshot_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = snapshots.count
            nextPrimaryID = snapshots.last?.snapshotId
            nextSecondaryID = nil
            transferItems = snapshots.compactMap { deviceTransferSnapshot in
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferSnapshot, key: key)
                    return TransferItem(rawItem: deviceTransferSnapshot, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .safeSnapshot:
            let safeSnapshots: [SafeSnapshot] = blocking(client) {
                try await $0.deviceTransferRecords(table: "safe_snapshots", idColumn: "snapshot_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = safeSnapshots.count
            nextPrimaryID = safeSnapshots.last?.snapshotID
            nextSecondaryID = nil
            transferItems = safeSnapshots.compactMap { safeSnapshot in
                let deviceTransferSafeSnapshot = DeviceTransferSafeSnapshot(safeSnapshot: safeSnapshot)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferSafeSnapshot, key: key)
                    return TransferItem(rawItem: safeSnapshot, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .sticker:
            let stickers: [Sticker] = blocking(client) {
                try await $0.deviceTransferRecords(table: "stickers", idColumn: "sticker_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = stickers.count
            nextPrimaryID = stickers.last?.stickerID
            nextSecondaryID = nil
            transferItems = stickers.compactMap { sticker in
                let deviceTransferSticker = DeviceTransferSticker(sticker: sticker)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferSticker, key: key)
                    return TransferItem(rawItem: sticker, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .pinMessage:
            let pinMessages: [PinMessage] = blocking(client) {
                try await $0.deviceTransferRecords(table: "pin_messages", idColumn: "message_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = pinMessages.count
            nextPrimaryID = pinMessages.last?.messageID
            nextSecondaryID = nil
            transferItems = pinMessages.compactMap { pinMessage in
                let deviceTransferPinMessage = DeviceTransferPinMessage(pinMessage: pinMessage)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferPinMessage, key: key)
                    return TransferItem(rawItem: pinMessage, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .transcriptMessage:
            let transcriptMessages: [TranscriptMessage] = blocking(client) {
                try await $0.deviceTransferRecords(table: "transcript_messages", primaryIDColumn: "transcript_id", secondaryIDColumn: "message_id", limit: self.limit, after: location.primaryID, secondaryID: location.secondaryID)
            } ?? []
            databaseItemCount = transcriptMessages.count
            nextPrimaryID = transcriptMessages.last?.transcriptID
            nextSecondaryID = transcriptMessages.last?.messageID
            transferItems = transcriptMessages.compactMap { transcriptMessage in
                let deviceTransferTranscriptMessage = DeviceTransferTranscriptMessage(transcriptMessage: transcriptMessage, to: remotePlatform)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferTranscriptMessage, key: key)
                    if let mediaURL = transcriptMessage.mediaURL,
                       !mediaURL.isEmpty,
                       transcriptMessage.mediaStatus == MediaStatus.done.rawValue,
                       let url = attachments.transcriptFileURL(transcriptID: transcriptMessage.transcriptID, filename: mediaURL)
                    {
                        let attachment = TransferItem.Attachment(messageID: transcriptMessage.messageID, url: url)
                        return TransferItem(rawItem: transcriptMessage, outputData: outputData, attachment: attachment)
                    } else {
                        return TransferItem(rawItem: transcriptMessage, outputData: outputData, attachment: nil)
                    }
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .message:
            let messages: [Message] = blocking(client) {
                try await $0.deviceTransferRecords(table: "messages", idColumn: "id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = messages.count
            nextPrimaryID = messages.last?.messageID
            nextSecondaryID = nil
            transferItems = messages.compactMap { message in
                let deviceTransferMessage = DeviceTransferMessage(message: message, to: remotePlatform)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferMessage, key: key)
                    if let mediaURL = message.mediaURL,
                       !mediaURL.isEmpty,
                       message.mediaStatus == MediaStatus.done.rawValue,
                       let category = AttachmentStorageDirectory(messageCategory: message.category),
                       let url = attachments.fileURL(for: category, filename: mediaURL)
                    {
                        let attachment = TransferItem.Attachment(messageID: message.messageID, url: url)
                        return TransferItem(rawItem: message, outputData: outputData, attachment: attachment)
                    } else {
                        return TransferItem(rawItem: message, outputData: outputData, attachment: nil)
                    }
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .messageMention:
            let messageMentions: [MessageMention] = blocking(client) {
                try await $0.deviceTransferRecords(table: "message_mentions", idColumn: "message_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = messageMentions.count
            nextPrimaryID = messageMentions.last?.messageID
            nextSecondaryID = nil
            transferItems = messageMentions.compactMap { messageMention in
                let deviceTransferMessageMention = DeviceTransferMessageMention(messageMention: messageMention)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferMessageMention, key: key)
                    return TransferItem(rawItem: messageMention, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        case .expiredMessage:
            let expiredMessages: [ExpiredMessage] = blocking(client) {
                try await $0.deviceTransferRecords(table: "expired_messages", idColumn: "message_id", limit: self.limit, after: location.primaryID)
            } ?? []
            databaseItemCount = expiredMessages.count
            nextPrimaryID = expiredMessages.last?.messageID
            nextSecondaryID = nil
            transferItems = expiredMessages.compactMap { expiredMessage in
                let deviceTransferExpiredMessage = DeviceTransferExpiredMessage(expiredMessage: expiredMessage)
                do {
                    let outputData = try DeviceTransferProtocol.output(type: location.type, data: deviceTransferExpiredMessage, key: key)
                    return TransferItem(rawItem: expiredMessage, outputData: outputData, attachment: nil)
                } catch {
                    client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Failed to output: \(error)")
                    return nil
                }
            }
        }
        return (databaseItemCount, transferItems, nextPrimaryID, nextSecondaryID)
    }
    
    // Only throw fatal errors, like encryption failure for now
    private func readAttachment(_ attachment: TransferItem.Attachment, using block: (Data, inout Bool) -> Void) throws -> Bool {
        let url = attachment.url
        let fileSize = Int(FileManager.default.fileSize(url.path))
        guard fileSize > 0 else {
            return false
        }
        
        guard let idData = UUID(uuidString: attachment.messageID)?.data else {
            client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Invalid mid: \(attachment.messageID)")
            return false
        }
        guard let stream = InputStream(url: url) else {
            client.logs.general.info(category: "DeviceTransferServerDataSource", message: "Open stream failed: \(url)")
            return false
        }
        guard let iv = try? SecureRandom.bytes(count: DeviceTransferProtocol.ivDataCount) else {
            client.logs.general.error(category: "DeviceTransferServerDataSource", message: "Unable to generate iv for attachment")
            return false
        }
#if DEBUG
        MixinLogger.debug(category: "DeviceTransferServerDataSource", message: "Send File: \(url)")
#endif
        
        let encryptor = try AESCBCCryptor(operation: .encrypt, key: key.aes, iv: iv)
        let encryptedFileSize = ((fileSize / AESCBCCryptor.ivSize) + 1) * AESCBCCryptor.ivSize
        
        var stop = false
        var hmac = HMACSHA256(key: key.hmac)
        
        let length = idData.count + iv.count + encryptedFileSize
        let header = DeviceTransferHeader(type: .file, length: Int32(length))
        let headerData = header.encoded()
        block(headerData, &stop)
        if stop {
            return false
        }
        
        block(idData, &stop)
        if stop {
            return false
        }
        hmac.update(data: idData)
        
        block(iv, &stop)
        if stop {
            return false
        }
        hmac.update(data: iv)
        
        stream.open()
        while stream.hasBytesAvailable {
            let bytesRead = stream.read(fileContentBuffer, maxLength: fileChunkSize)
            guard bytesRead > 0 else {
                if let error = stream.streamError {
                    client.logs.general.error(category: "DeviceTransferServerDataSender", message: "Read stream failed: \(error), path: \(url.path)")
                }
                break
            }
            let chunk = Data(bytesNoCopy: fileContentBuffer, count: bytesRead, deallocator: .none)
            let encryptedChunk = try encryptor.update(chunk)
            hmac.update(data: encryptedChunk)
            block(encryptedChunk, &stop)
            if stop {
                break
            }
        }
        stream.close()
        
        let finalChunk = try encryptor.finalize()
        hmac.update(data: finalChunk)
        block(finalChunk, &stop)
        
        let hmacData = hmac.finalize()
        block(hmacData, &stop)
        return true
    }
    
}
