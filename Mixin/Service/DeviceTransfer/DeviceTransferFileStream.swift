import Foundation
import MixinClient

class DeviceTransferFileStream: InstanceInitializable {
    
    let id: UUID
    
    fileprivate init(id: UUID) {
        self.id = id
    }
    
    convenience init(
        client: MixinClient,
        context: DeviceTransferProtocol.FileContext,
        key: DeviceTransferKey,
    ) {
        if let impl = DeviceTransferFileStreamImpl(client: client, context, key: key) {
            self.init(instance: impl as! Self)
        } else {
            self.init(id: context.fileHeader.id)
        }
    }
    
    func write(data: Data) throws {
        
    }
    
    func close() {
        
    }
    
}

fileprivate final class DeviceTransferFileStreamImpl: DeviceTransferFileStream {
    
    private let tempURL: URL
    private let handle: FileHandle
    private let destinationURLs: [URL]
    private let logger: MixinLogger
    private let fileManager: FileManager = .default
    
    private var decryptor: AESCBCCryptor
    private var remainingDataCount: Int
    private var localHMAC: HMACSHA256
    private var remoteHMAC = Data(capacity: DeviceTransferProtocol.hmacDataCount)
    
    init?(
        client: MixinClient,
        _ context: DeviceTransferProtocol.FileContext,
        key: DeviceTransferKey,
    ) {
        let logger = client.logs.general
        let decryptor: AESCBCCryptor
        do {
            decryptor = try AESCBCCryptor(operation: .decrypt, key: key.aes, iv: context.fileHeader.iv)
        } catch {
            logger.error(category: "DeviceTransferFileStream", message: "Failed to init cryptor: \(error)")
            return nil
        }
        
        let id = context.fileHeader.id.uuidString.lowercased()
        let idData = context.fileHeader.id.data
        
        let attachments = client.attachments
        let semaphore = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            var value: (messageCategory: String?, messageMediaURL: String?, transcriptID: String?, transcriptMediaURL: String?)?
        }
        let box = Box()
        Task.detached {
            do {
                box.value = try await client.deviceTransferAttachmentLocation(messageID: id)
            } catch {
                logger.error(category: "DeviceTransferFileStream", message: "Failed to locate \(id): \(error)")
            }
            semaphore.signal()
        }
        semaphore.wait()
        guard let location = box.value else {
            logger.warning(category: "DeviceTransferFileStream", message: "No message found for: \(id)")
            return nil
        }
        
        var destinationURLs: [URL] = []
        if let messageCategory = location.messageCategory,
           let mediaURL = location.messageMediaURL
        {
            guard let category = AttachmentStorageDirectory(messageCategory: messageCategory) else {
                logger.error(category: "DeviceTransferFileStream", message: "Invalid category: \(messageCategory)")
                return nil
            }
            if let url = attachments.fileURL(for: category, filename: mediaURL) {
                destinationURLs.append(url)
            }
        }
        if let transcriptID = location.transcriptID,
           let mediaURL = location.transcriptMediaURL,
           let url = attachments.transcriptFileURL(transcriptID: transcriptID, filename: mediaURL)
        {
            destinationURLs.append(url)
        }
        guard !destinationURLs.isEmpty else {
            logger.warning(category: "DeviceTransferFileStream", message: "No message found for: \(id)")
            return nil
        }
        
        do {
            let tempURL = fileManager.temporaryDirectory.appendingPathComponent("devicetransfer.tmp")
            if fileManager.fileExists(atPath: tempURL.path) {
                try fileManager.removeItem(at: tempURL)
            }
            fileManager.createFile(atPath: tempURL.path, contents: nil)
            
            self.tempURL = tempURL
            self.handle = try FileHandle(forWritingTo: tempURL)
            self.destinationURLs = destinationURLs
            self.logger = logger
            self.decryptor = decryptor
            self.remainingDataCount = Int(context.header.length) - idData.count - DeviceTransferProtocol.ivDataCount
            self.localHMAC = HMACSHA256(key: key.hmac)
            super.init(id: context.fileHeader.id)
            
            localHMAC.update(data: idData)
            localHMAC.update(data: context.fileHeader.iv)
        } catch {
            logger.error(category: "DeviceTransferFileStream", message: error.localizedDescription)
            assertionFailure()
            return nil
        }
    }
    
    override func write(data: Data) throws {
        if remainingDataCount == 0 {
            remoteHMAC.append(data)
        } else if data.count >= remainingDataCount {
            let encryptedFileData = data.prefix(remainingDataCount)
            localHMAC.update(data: encryptedFileData)
            
            let decryptedFileData = try decryptor.update(encryptedFileData)
            try handle.write(contentsOf: decryptedFileData)
            
            let hmacSliceCount = data.count - remainingDataCount
            if hmacSliceCount > 0 {
                let hmacSliceData = data.suffix(hmacSliceCount)
                remoteHMAC.append(hmacSliceData)
            }
            
            remainingDataCount = 0
        } else {
            localHMAC.update(data: data)
            
            let decrypted = try decryptor.update(data)
            try handle.write(contentsOf: decrypted)
            
            remainingDataCount -= data.count
        }
    }
    
    override func close() {
        defer {
            try? fileManager.removeItem(at: tempURL)
        }
        
        do {
            let finalData = try decryptor.finalize()
            try handle.write(contentsOf: finalData)
            try handle.close()
        } catch {
            // The file is incomplete even if the HMAC matches
            logger.error(category: "DeviceTransferFileStream", message: "\(id) Close: \(error)")
            return
        }
        
        guard remoteHMAC.count == DeviceTransferProtocol.hmacDataCount else {
            logger.error(category: "DeviceTransferFileStream", message: "\(id) Invalid HMAC: \(remoteHMAC.count)")
            return
        }
        let localHMAC = localHMAC.finalize()
        guard localHMAC == remoteHMAC else {
            let local = localHMAC.base64EncodedString()
            let remote = remoteHMAC.base64EncodedString()
            logger.error(category: "DeviceTransferFileStream", message: "\(id) Local HMAC: \(local), Remote HMAC: \(remote)")
            return
        }
        
        for destinationURL in destinationURLs {
            let path = destinationURL.path
            if fileManager.fileExists(atPath: path) {
                if fileManager.fileSize(path) == 0 {
                    try? fileManager.removeItem(atPath: path)
                } else {
                    continue
                }
            }
            do {
                // Attachment directories don't exist on a new install
                try fileManager.createDirectoryIfNotExists(at: destinationURL.deletingLastPathComponent())
                try fileManager.copyItem(at: tempURL, to: destinationURL)
            } catch {
                logger.error(category: "DeviceTransferFileStream", message: "\(id) Not copied: \(error)")
            }
        }
    }
    
}
