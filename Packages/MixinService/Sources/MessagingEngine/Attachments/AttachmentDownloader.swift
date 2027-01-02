import Foundation
import MessagingCrypto
import MixinTransport

struct AttachmentDownloader: Sendable {
    
    let httpClient: HTTPClient
    
    func download(
        from viewURL: URL,
        to destinationURL: URL,
        mediaKey: Data?,
        mediaDigest: Data?,
        onProgress: @escaping @Sendable (Double) -> Void,
    ) async throws {
        if let mediaKey, !mediaKey.isEmpty, let mediaDigest, !mediaDigest.isEmpty {
            let stream: AttachmentDecryptingOutputStream
            do {
                stream = try AttachmentDecryptingOutputStream(
                    url: destinationURL,
                    key: mediaKey,
                    digest: mediaDigest,
                )
            } catch {
                throw AttachmentTransferError.streamFailed(error.localizedDescription)
            }
            try await httpClient.downloadAttachment(
                from: viewURL,
                to: stream,
                onProgress: onProgress,
            )
        } else {
            try await httpClient.downloadFile(
                from: viewURL,
                to: destinationURL,
                onProgress: onProgress,
            )
        }
    }
    
}
