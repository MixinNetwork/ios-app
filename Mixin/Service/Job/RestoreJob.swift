import Foundation
import MixinClient
import Zip
import os

/// Copies media in the iCloud backup to local storage, after the database is restored.
final class RestoreJob: Sendable {
    
    private struct Item {
        let source: URL
        let destination: URL
        let isArchive: Bool
    }
    
    private let client: MixinClient
    private let state = OSAllocatedUnfairLock<Double>(initialState: 0)
    
    init(client: MixinClient) {
        self.client = client
    }
    
    /// Items that are not downloaded may be listed as ".<filename>.icloud"
    static func filename(cloudItemName name: String) -> String {
        let suffix = ".icloud"
        guard name.hasPrefix("."), name.hasSuffix(suffix), name.count > suffix.count + 1 else {
            return name
        }
        return String(name.dropFirst().dropLast(suffix.count))
    }
    
    func progress() -> Double {
        state.withLock { $0 }
    }
    
    /// Clears `canRestoreMedia` only when every item is restored. Otherwise the next run tries again.
    @concurrent
    func run() async throws {
        let files = FileManager.default
        let defaults = client.userDefaults
        guard defaults.account[.canRestoreMedia] else {
            return
        }
        guard files.ubiquityIdentityToken != nil,
              let directory = BackupJob.directory(identityNumber: client.identityNumber),
              directory.fileExists
        else {
            return
        }
        let network = NetworkPathMonitor()
        network.start(onStatusChange: { _ in })
        defer { network.stop() }
        while network.currentStatus == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        func checkAvailability() throws {
            try Task.checkCancellation()
            guard network.currentStatus?.isWiFiOrEthernet == true else {
                throw CancellationError()
            }
        }
        try checkAvailability()
        
        var items: [Item] = []
        // Archives are made by legacy versions
        let archives: [(name: String, category: AttachmentStorageDirectory)] = [
            ("mixin.photos.zip", .photos),
            ("mixin.audios.zip", .audios),
        ]
        for archive in archives {
            let source = directory.appendingPathComponent(archive.name)
            if source.isStoredCloud {
                let destination = client.attachments.directoryURL(for: archive.category)
                items.append(Item(source: source, destination: destination, isArchive: true))
            }
        }
        for category in AttachmentStorageDirectory.allCases {
            let local = client.attachments.directoryURL(for: category)
            try files.createDirectory(at: local, withIntermediateDirectories: true)
            let cloud = directory.appendingPathComponent(category.rawValue, isDirectory: true)
            guard cloud.fileExists else {
                continue
            }
            for name in try files.contentsOfDirectory(atPath: cloud.path) {
                let filename = Self.filename(cloudItemName: name)
                let item = Item(
                    source: cloud.appendingPathComponent(filename),
                    destination: local.appendingPathComponent(filename),
                    isArchive: false,
                )
                items.append(item)
            }
        }
        
        var firstError: (any Error)?
        func recordFailure(_ error: any Error, item: Item) {
            client.logs.general.error(
                category: "RestoreJob",
                message: "Failed to restore: \(item.source.suffix(base: directory)), error: \(error)",
            )
            firstError = firstError ?? error
        }
        
        var pending: [Item] = []
        for item in items {
            try checkAvailability()
            do {
                if !item.source.isDownloaded {
                    try files.startDownloadingUbiquitousItem(at: item.source)
                }
                pending.append(item)
            } catch {
                recordFailure(error, item: item)
            }
        }
        while !pending.isEmpty {
            var downloading: [Item] = []
            for item in pending {
                try checkAvailability()
                do {
                    // Cached values are not removed automatically outside of the main thread
                    var source = item.source
                    source.removeAllCachedResourceValues()
                    let values = try source.resourceValues(forKeys: [
                        .ubiquitousItemDownloadingStatusKey,
                        .ubiquitousItemDownloadingErrorKey,
                    ])
                    if let error = values.ubiquitousItemDownloadingError {
                        throw error
                    }
                    guard values.ubiquitousItemDownloadingStatus == .current else {
                        downloading.append(item)
                        continue
                    }
                    if item.isArchive {
                        try Zip.unzipFile(source, destination: item.destination, overwrite: true, password: nil)
                    } else if !item.destination.fileExists || item.destination.fileSize != source.fileSize {
                        // Never leave a partial file at the destination
                        let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        defer { try? files.removeItem(at: temporary) }
                        try files.copyItem(at: source, to: temporary)
                        if item.destination.fileExists {
                            try files.removeItem(at: item.destination)
                        }
                        try files.moveItem(at: temporary, to: item.destination)
                    }
                } catch {
                    recordFailure(error, item: item)
                }
            }
            pending = downloading
            let progress = Double(items.count - pending.count) / Double(items.count)
            state.withLock { $0 = progress }
            if !pending.isEmpty {
                try await Task.sleep(for: .seconds(1))
            }
        }
        try checkAvailability()
        if let firstError {
            throw firstError
        }
        defaults.account[.canRestoreMedia] = false
        client.logs.general.info(category: "RestoreJob", message: "Restored \(items.count) items")
    }
    
}
