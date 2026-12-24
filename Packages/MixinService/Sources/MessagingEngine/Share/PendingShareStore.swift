import Foundation
import MixinFoundation

/// Hands over shares from the Share Extension to the main app through the file system.
///
/// Each share is a directory of a manifest and prepared attachments. The path extension tells its
/// status, and every transition is a rename, which succeeds for only one of the competing processes:
/// - `<id>.partial`: being written, or withdrawn
/// - `<id>`: staged
/// - `<id>.accepted`: claimed, being enqueued
/// - `<id>.rejected`: an empty directory, left for the extension to know
///
/// The directory is removed once the messages are saved.
package struct PendingShareStore: Sendable {
    
    private static let directoryName = "PendingShares"
    private static let manifestFilename = "manifest.json"
    private static let partialExtension = "partial"
    private static let acceptedExtension = "accepted"
    private static let rejectedExtension = "rejected"
    private static let leftoverLifetime: TimeInterval = 24 * 60 * 60
    
    private let accountDirectoryURL: URL
    
    private var directoryURL: URL {
        accountDirectoryURL.appendingPathComponent(Self.directoryName, isDirectory: true)
    }
    
    package init(accountDirectoryURL: URL) {
        self.accountDirectoryURL = accountDirectoryURL
    }
    
    /// Returns the ID of the share. Images and videos are converted here, because video encoding is not available
    /// for the main app in background.
    package func stage(
        _ inputs: [SharedMediaInput],
        conversationID: String,
        recipientID: String?,
    ) async throws(MessagingEngineError) -> String {
        guard !conversationID.isEmpty else {
            throw .invalidConversation(conversationID)
        }
        guard !inputs.isEmpty else {
            throw .invalidMessage("Nothing to share")
        }
        let id = UUID().uuidString.lowercased()
        let stagedURL = directoryURL.appendingPathComponent(id, isDirectory: true)
        let partialURL = stagedURL.appendingPathExtension(Self.partialExtension)
        do {
            try FileManager.default.createDirectory(at: partialURL, withIntermediateDirectories: true)
            let preparer = ShareMediaPreparer(
                storageLocation: AttachmentStorageLocation(accountDirectoryURL: partialURL),
            )
            var items: [PendingShare.Item] = []
            for input in inputs {
                try Task.checkCancellation()
                let prepared = try await preparer.prepare(
                    messageID: UUID().uuidString.lowercased(),
                    input: input,
                    conversationID: conversationID,
                    recipientID: recipientID,
                    security: .plain, // Placeholder, not saved
                    expireIn: 0,
                )
                let item = PendingShare.Item(
                    messageID: prepared.request.messageID,
                    content: try PendingShare.Content(payload: prepared.request.payload),
                )
                items.append(item)
            }
            let share = PendingShare(
                conversationID: conversationID,
                recipientID: recipientID,
                items: items,
            )
            let manifest = try JSONEncoder.default.encode(share)
            try manifest.write(to: partialURL.appendingPathComponent(Self.manifestFilename))
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: partialURL, to: stagedURL)
            return id
        } catch {
            try? FileManager.default.removeItem(at: partialURL)
            throw MessagingEngineError.map(error)
        }
    }
    
    package func status(id: String) -> PendingShareStatus {
        let stagedURL = directoryURL.appendingPathComponent(id, isDirectory: true)
        // Check in the order of transitions, otherwise a concurrent rename may be missed.
        if FileManager.default.fileExists(atPath: stagedURL.path) {
            return .staged
        }
        if FileManager.default.fileExists(atPath: stagedURL.appendingPathExtension(Self.acceptedExtension).path) {
            return .accepted
        }
        if FileManager.default.fileExists(atPath: stagedURL.appendingPathExtension(Self.rejectedExtension).path) {
            return .rejected
        }
        return .enqueued
    }
    
    /// Returns `false` if the share has been accepted.
    package func withdraw(id: String) -> Bool {
        let stagedURL = directoryURL.appendingPathComponent(id, isDirectory: true)
        let partialURL = stagedURL.appendingPathExtension(Self.partialExtension)
        do {
            try FileManager.default.moveItem(at: stagedURL, to: partialURL)
        } catch {
            return false
        }
        try? FileManager.default.removeItem(at: partialURL)
        return true
    }
    
    /// Claims staged shares. Returns them with those left by an interrupted attempt, from the oldest.
    func acceptAll() -> [(id: String, directoryURL: URL)] {
        let contents = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.creationDateKey],
        )
        var accepted: [(id: String, directoryURL: URL, creationDate: Date)] = []
        for url in contents ?? [] {
            let creationDate = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            let id = url.deletingPathExtension().lastPathComponent
            switch url.pathExtension {
            case "":
                let acceptedURL = url.appendingPathExtension(Self.acceptedExtension)
                do {
                    try FileManager.default.moveItem(at: url, to: acceptedURL)
                } catch {
                    // Withdrawn just now
                    continue
                }
                accepted.append((id, acceptedURL, creationDate))
            case Self.acceptedExtension:
                accepted.append((id, url, creationDate))
            default:
                if creationDate.addingTimeInterval(Self.leftoverLifetime) < Date() {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        return accepted
            .sorted { $0.creationDate < $1.creationDate }
            .map { ($0.id, $0.directoryURL) }
    }
    
    func reject(id: String) {
        let stagedURL = directoryURL.appendingPathComponent(id, isDirectory: true)
        // Create the mark first, a missing directory means success.
        try? FileManager.default.createDirectory(
            at: stagedURL.appendingPathExtension(Self.rejectedExtension),
            withIntermediateDirectories: true,
        )
        try? FileManager.default.removeItem(at: stagedURL.appendingPathExtension(Self.acceptedExtension))
    }
    
    func share(at directoryURL: URL) throws -> PendingShare {
        let manifest = try Data(contentsOf: directoryURL.appendingPathComponent(Self.manifestFilename))
        do {
            return try JSONDecoder.default.decode(PendingShare.self, from: manifest)
        } catch {
            throw MessagingEngineError.invalidMessage("Invalid manifest: \(error)")
        }
    }
    
    /// Moves files to where attachments are stored. Files moved by an interrupted attempt are kept.
    func moveAttachments(of item: PendingShare.Item, from directoryURL: URL) throws {
        let directory: AttachmentStorageDirectory
        let filename: String
        switch item.content {
        case .text, .post:
            return
        case let .image(draft):
            directory = .photos
            filename = draft.mediaURL
        case let .video(draft):
            directory = .videos
            filename = draft.mediaURL
        case let .audio(draft):
            directory = .audios
            filename = draft.mediaURL
        case let .data(draft):
            directory = .files
            filename = draft.mediaURL
        }
        let source = AttachmentStorageLocation(accountDirectoryURL: directoryURL)
        let destination = AttachmentStorageLocation(accountDirectoryURL: accountDirectoryURL)
        try FileManager.default.createDirectory(
            at: destination.directoryURL(for: directory),
            withIntermediateDirectories: true,
        )
        guard let sourceURL = source.fileURL(for: directory, filename: filename),
              let destinationURL = destination.fileURL(for: directory, filename: filename)
        else {
            throw MessagingEngineError.invalidMessage("Invalid attachment filename")
        }
        if directory == .videos,
           let sourceThumbnailURL = source.videoThumbnailURL(videoFilename: filename),
           let destinationThumbnailURL = destination.videoThumbnailURL(videoFilename: filename),
           FileManager.default.fileExists(atPath: sourceThumbnailURL.path),
           !FileManager.default.fileExists(atPath: destinationThumbnailURL.path)
        {
            try FileManager.default.moveItem(at: sourceThumbnailURL, to: destinationThumbnailURL)
        }
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            return
        }
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw MessagingEngineError.invalidMessage("Staged attachment is missing")
        }
        try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
    }
    
    func remove(at directoryURL: URL) {
        try? FileManager.default.removeItem(at: directoryURL)
    }
    
    package func removeAll() {
        remove(at: directoryURL)
    }
    
}
