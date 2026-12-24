import Foundation
import MixinFoundation
import MixinStorage

enum RecalledAttachment {
    
    static func remove(for message: Message, userStore: UserStore, logger: MixinLogger) {
        let location = AttachmentStorageLocation(
            accountDirectoryURL: userStore.databaseURL.deletingLastPathComponent(),
        )
        var urls: [URL] = []
        if message.category.hasSuffix("_TRANSCRIPT") {
            if let transcriptDir = location.transcriptDirectoryURL(transcriptID: message.messageID) {
                urls.append(transcriptDir)
            }
        } else if let directory = AttachmentStorageDirectory(messageCategory: message.category),
                  let filename = message.mediaURL,
                  let fileURL = location.fileURL(for: directory, filename: filename)
        {
            urls.append(fileURL)
            if directory == .videos,
               let thumbnailURL = location.videoThumbnailURL(videoFilename: filename)
            {
                urls.append(thumbnailURL)
            }
        }
        guard !urls.isEmpty else {
            return
        }
        for url in Set(urls) {
            do {
                try FileManager.default.removeItem(at: url)
            } catch CocoaError.fileNoSuchFile {
                continue
            } catch {
                logger.warning(
                    category: "RecalledAttachment",
                    message: "Could not remove attachment file",
                    metadata: ["messageID": message.messageID, "error": error.localizedDescription],
                )
            }
        }
    }
    
}
