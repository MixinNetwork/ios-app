import Foundation
import MixinClient
import os

final class BackupJob: Sendable {
    
    struct Progress: Sendable {
        var isBackingUp = true
        var totalFileSize: Int64 = 0
        var backupTotalSize: Int64 = 0
        var backupSize: Int64 = 0
        var uploadedSize: Int64 = 0
    }
    
    static let backupDidChangeNotification = Notification.Name("one.mixin.messenger.Application.backupDidChange")
    
    private let client: MixinClient
    private let state = OSAllocatedUnfairLock(initialState: Progress())
    
    init(client: MixinClient) {
        self.client = client
    }
    
    static func directory(identityNumber: String) -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent(identityNumber)
            .appendingPathComponent("Backup")
    }
    
    func progress() -> Progress {
        state.withLock { $0 }
    }
    
    @concurrent
    func run(immediately: Bool) async throws {
        let files = FileManager.default
        guard files.ubiquityIdentityToken != nil, let directory = Self.directory(identityNumber: client.identityNumber) else {
            return
        }
        let defaults = client.userDefaults
        if !immediately {
            let frequency = AutoBackup(rawValue: defaults.user[.autoBackupRawValue]) ?? .off
            let days: TimeInterval
            switch frequency {
            case .off:
                return
            case .daily:
                days = 1
            case .weekly:
                days = 7
            case .monthly:
                days = 30
            }
            if !defaults.account[.hasUnfinishedBackup],
               let lastBackup = defaults.user[.lastBackupDate],
               -lastBackup.timeIntervalSinceNow < days * 86400
            {
                return
            }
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
        defaults.account[.hasUnfinishedBackup] = true
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let snapshot = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: snapshot) }
        let vacuum = defaults.database[.isFTSInitialized] && -defaults.database[.vacuumDate].timeIntervalSinceNow >= 14 * 86400
        try await client.userStore { store in
            if vacuum {
                try await store.performMaintenance(.vacuum)
                defaults.database[.vacuumDate] = Date()
            }
            try await store.performMaintenance(.backup(snapshot))
        }
        try checkAvailability()
        var uploads: [(source: URL, destination: URL)] = []
        var pending: [URL: Int64] = [:]
        var progress = Progress()
        var firstError: (any Error)?
        // A single broken file must not prevent others from being backed up
        func recordFailure(_ error: any Error, destination: URL) {
            client.logs.general.error(
                category: "BackupJob",
                message: "Failed to back up: \(destination.suffix(base: directory)), error: \(error)",
            )
            firstError = firstError ?? error
        }
        func include(_ source: URL, destination: URL) throws {
            let size = Int64(try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            progress.totalFileSize += size
            if !destination.fileExists || destination.fileSize != size {
                uploads.append((source, destination))
                progress.backupTotalSize += size
            } else if (try? destination.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey]).ubiquitousItemIsUploaded) == true {
                progress.uploadedSize += size
                return
            }
            pending[destination] = size
        }
        try include(snapshot, destination: directory.appendingPathComponent(backupDatabaseName))
        // The cloud may have the only copy of media that is not restored yet. Don't remove any of them.
        let isMediaRestorePending = defaults.account[.canRestoreMedia]
        for category in AttachmentStorageDirectory.allCases {
            try checkAvailability()
            let cloud = directory.appendingPathComponent(category.rawValue, isDirectory: true)
            if (category == .files && !defaults.user[.backupFiles]) || (category == .videos && !defaults.user[.backupVideos]) {
                if !isMediaRestorePending {
                    try? files.removeItem(at: cloud)
                }
                continue
            }
            try files.createDirectory(at: cloud, withIntermediateDirectories: true)
            let local = client.attachments.directoryURL(for: category)
            let names = local.fileExists ? Set(try files.contentsOfDirectory(atPath: local.path)) : []
            for name in try files.contentsOfDirectory(atPath: cloud.path) where !names.contains(name) {
                try checkAvailability()
                if isMediaRestorePending, !names.contains(RestoreJob.filename(cloudItemName: name)) {
                    continue
                }
                try? files.removeItem(at: cloud.appendingPathComponent(name))
            }
            for name in names {
                try checkAvailability()
                let source = local.appendingPathComponent(name)
                let destination = cloud.appendingPathComponent(name)
                do {
                    try include(source, destination: destination)
                } catch {
                    // Attachments can be deleted at any time, that's not a failure
                    if source.fileExists {
                        recordFailure(error, destination: destination)
                    }
                }
            }
        }
        state.withLock { [progress] in $0 = progress }
        for (source, destination) in uploads {
            try checkAvailability()
            let size = pending[destination] ?? 0
            do {
                let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? files.removeItem(at: temporary) }
                try files.copyItem(at: source, to: temporary)
                if destination.fileExists {
                    try files.removeItem(at: destination)
                }
                try files.setUbiquitous(true, itemAt: temporary, destinationURL: destination)
                progress.backupSize += size
            } catch {
                pending.removeValue(forKey: destination)
                progress.backupTotalSize -= size
                if source.fileExists {
                    recordFailure(error, destination: destination)
                } else {
                    progress.totalFileSize -= size
                }
            }
            state.withLock { [progress] in $0 = progress }
        }
        progress.isBackingUp = false
        state.withLock { [progress] in $0 = progress }
        while !pending.isEmpty {
            try checkAvailability()
            for (destination, size) in pending {
                // Cached values are not removed automatically outside of the main thread
                var url = destination
                url.removeAllCachedResourceValues()
                do {
                    let values = try url.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey, .ubiquitousItemUploadingErrorKey])
                    if values.ubiquitousItemIsUploaded == true {
                        pending.removeValue(forKey: destination)
                        progress.uploadedSize += size
                    } else if let error = values.ubiquitousItemUploadingError as? CocoaError,
                              error.code == .ubiquitousFileNotUploadedDueToQuota
                    {
                        throw error
                    }
                    // Keep waiting on other errors, iCloud retries the upload by itself
                } catch {
                    pending.removeValue(forKey: destination)
                    recordFailure(error, destination: destination)
                }
            }
            state.withLock { [progress] in $0 = progress }
            if !pending.isEmpty {
                try await Task.sleep(for: .seconds(1))
            }
        }
        try checkAvailability()
        if let firstError {
            // Leave the backup unfinished to try the failed files again next time
            throw firstError
        }
        if !isMediaRestorePending {
            removeOldFiles(backupDir: directory)
        }
        defaults.user[.lastBackupDate] = Date()
        defaults.user[.lastBackupSize] = progress.totalFileSize
        defaults.account[.hasUnfinishedBackup] = false
    }
    
    private func removeOldFiles(backupDir: URL) {
        let files = ["mixin.backup.db",
                     "mixin.photos.zip",
                     "mixin.audios.zip"]

        let baseDir = try! FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        for file in files {
            let cloudURL = backupDir.appendingPathComponent(file)
            if cloudURL.isStoredCloud {
                try? FileManager.default.removeItem(at: cloudURL)
            }

            if file.hasSuffix(".zip") {
                let localURL = baseDir.appendingPathComponent(file)
                if localURL.fileExists {
                    try? FileManager.default.removeItem(at: localURL)
                }
            }
        }
    }
}
