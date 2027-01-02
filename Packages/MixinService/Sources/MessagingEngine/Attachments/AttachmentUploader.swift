import Foundation
import MessagingCrypto
import MixinTransport

struct AttachmentUploader: Sendable {
    
    let httpClient: HTTPClient
    let eventBus: MessagingEventBus
    let transfers: AttachmentTransferMonitor
    
    func upload(
        at fileURL: URL,
        to uploadURL: URL,
        encrypted: Bool,
        transcriptID: String?,
        messageID: String,
        conversationID: String?,
    ) async throws -> (key: Data?, digest: Data?) {
        let progressTracker = AttachmentProgressReporter(
            transcriptID: transcriptID,
            messageID: messageID,
            conversationID: conversationID,
            direction: .upload,
            transfers: transfers,
            eventBus: eventBus,
        )
        if encrypted {
            let stream: AttachmentEncryptingInputStream
            do {
                stream = try AttachmentEncryptingInputStream(fileURL: fileURL)
            } catch {
                throw AttachmentTransferError.streamFailed(error.localizedDescription)
            }
            let key = stream.key
            let digestReader = stream.digestReader
            let contentLength = stream.contentLength
            try await httpClient.uploadAttachment(
                to: uploadURL,
                bodyStream: stream,
                contentLength: contentLength,
                onProgress: { progress in
                    progressTracker.report(progress)
                },
            )
            guard !key.isEmpty, let digest = digestReader.value, !digest.isEmpty else {
                throw AttachmentTransferError.streamFailed("Missing encryption key or digest after upload")
            }
            return (key: key, digest: digest)
        } else {
            let fileSize: Int
            do {
                let values = try fileURL.resourceValues(forKeys: [.fileSizeKey])
                guard let resolved = values.fileSize, resolved > 0 else {
                    throw AttachmentTransferError.fileIOFailed("Empty or unreadable attachment file at \(fileURL.path)")
                }
                fileSize = resolved
            } catch let error as AttachmentTransferError {
                throw error
            } catch {
                throw AttachmentTransferError.fileIOFailed(error.localizedDescription)
            }
            guard let stream = InputStream(url: fileURL) else {
                throw AttachmentTransferError.fileIOFailed("Unable to open input stream at \(fileURL.path)")
            }
            try await httpClient.uploadAttachment(
                to: uploadURL,
                bodyStream: stream,
                contentLength: fileSize,
                onProgress: { progress in
                    progressTracker.report(progress)
                },
            )
            return (key: nil, digest: nil)
        }
    }
    
}
