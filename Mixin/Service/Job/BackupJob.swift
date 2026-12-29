import Foundation
import MixinClient
import MixinReporting
import os

final class BackupJob: Sendable {
    
    struct Progress: Sendable {
        
        fileprivate(set) var isBackingUp = true
        fileprivate(set) var totalFileSize: Int64 = 0
        fileprivate(set) var backupTotalSize: Int64 = 0
        fileprivate(set) var backupSize: Int64 = 0
        
        fileprivate var monitors: [String: Int64] = [:]
        fileprivate var withoutUploadSize: Int64 = 0
        fileprivate var realUploadedSize: Int64 = 0
        
        var uploadedSize: Int64 {
            realUploadedSize + withoutUploadSize
        }
        
    }
    
    static let backupDidChangeNotification = Notification.Name("one.mixin.messenger.Application.backupDidChange")
    
    private let client: MixinClient
    private let immediatelyBackup: Bool
    private let networkMonitor = NetworkPathMonitor()
    private let state = OSAllocatedUnfairLock(initialState: Progress())
    private let monitorQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "one.mixin.messenger.queue.backup"
        return queue
    }()
    
    private var isContinueBackup: Bool {
        !Task.isCancelled && networkMonitor.currentStatus?.isWiFiOrEthernet == true
    }
    
    init(client: MixinClient, immediatelyBackup: Bool) {
        self.client = client
        self.immediatelyBackup = immediatelyBackup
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
    func run() async throws {
        guard FileManager.default.ubiquityIdentityToken != nil else {
            return
        }
        guard let backupUrl = Self.directory(identityNumber: client.identityNumber) else {
            return
        }
        let defaults = client.userDefaults
        let autoBackup = AutoBackup(rawValue: defaults.user[.autoBackupRawValue]) ?? .off
        
        networkMonitor.start(onStatusChange: { _ in })
        defer {
            networkMonitor.stop()
        }
        while networkMonitor.currentStatus == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        
        if !immediatelyBackup {
            guard autoBackup != .off, isContinueBackup else {
                return
            }
        }
        if !immediatelyBackup && !defaults.account[.hasUnfinishedBackup], let lastBackupDate = defaults.user[.lastBackupDate] {
            switch autoBackup {
            case .off:
                return
            case .daily:
                if -lastBackupDate.timeIntervalSinceNow < 86400 {
                    return
                }
            case .weekly:
                if -lastBackupDate.timeIntervalSinceNow < 86400 * 7 {
                    return
                }
            case .monthly:
                if -lastBackupDate.timeIntervalSinceNow < 86400 * 30 {
                    return
                }
            }
        }
        
        defaults.account[.hasUnfinishedBackup] = true
        
        try FileManager.default.createDirectory(at: backupUrl, withIntermediateDirectories: true, attributes: nil)
        
        var categories: [AttachmentStorageDirectory] = [.photos, .audios]
        if defaults.user[.backupFiles] {
            categories.append(.files)
        } else {
            let url = backupUrl.appendingPathComponent(AttachmentStorageDirectory.files.rawValue, isDirectory: true)
            try? FileManager.default.removeItem(at: url)
        }
        if defaults.user[.backupVideos] {
            categories.append(.videos)
        } else {
            let url = backupUrl.appendingPathComponent(AttachmentStorageDirectory.videos.rawValue, isDirectory: true)
            try? FileManager.default.removeItem(at: url)
        }
        
        var localPaths = Set<String>()
        var cloudPaths = Set<String>()
        
        for category in categories {
            let localUrl = client.attachments.directoryURL(for: category)
            let cloudUrl = backupUrl.appendingPathComponent(category.rawValue)
            
            if localUrl.fileExists {
                localPaths.formUnion(try FileManager.default.contentsOfDirectory(atPath: localUrl.path).map { "\(category.rawValue)/\($0)" })
            }
            if cloudUrl.fileExists {
                cloudPaths.formUnion(try FileManager.default.contentsOfDirectory(atPath: cloudUrl.path).map { "\(category.rawValue)/\($0)" })
            } else {
                try FileManager.default.createDirectory(at: cloudUrl, withIntermediateDirectories: true, attributes: nil)
            }
        }
        
        for path in cloudPaths {
            if !localPaths.contains(path) {
                try? FileManager.default.removeItem(at: backupUrl.appendingPathComponent(path))
            }
        }
        
        guard isContinueBackup else {
            return
        }
        
        var backupPaths: [String] = []
        var progress = Progress()
        
        for filename in localPaths {
            let localURL = client.attachments.chatDirectoryURL.appendingPathComponent(filename)
            let cloudURL = backupUrl.appendingPathComponent(filename)
            let localFileSize = FileManager.default.fileSize(localURL.path)
            let cloudExists = FileManager.default.fileExists(atPath: cloudURL.path)
            
            if !cloudExists || FileManager.default.fileSize(cloudURL.path) != localFileSize {
                backupPaths.append(filename)
                progress.backupTotalSize += localFileSize
            } else if cloudURL.isUploaded {
                progress.withoutUploadSize += localFileSize
            }
            progress.totalFileSize += localFileSize
        }
        
        let databaseURL = client.container.userDatabaseURL(identityNumber: client.identityNumber)
        let databaseFileSize = await getDatabaseFileSize(databaseURL: databaseURL)
        let databaseCloudURL = backupUrl.appendingPathComponent(backupDatabaseName)
        let isBackupDatabase = !FileManager.default.fileExists(atPath: databaseCloudURL.path) || FileManager.default.fileSize(databaseCloudURL.path) != databaseFileSize
        
        if !isBackupDatabase {
            progress.withoutUploadSize += databaseFileSize
            progress.totalFileSize += databaseFileSize
        }
        state.withLock { [progress] in $0 = progress }
        
        guard isContinueBackup else {
            return
        }
        
        // Replaces the semaphore: waiting on it doesn't block a thread, and ends when the task is cancelled
        let (queryStopped, continuation) = AsyncStream<Void>.makeStream()
        // Only accessed on `monitorQueue` once started
        nonisolated(unsafe) let query = NSMetadataQuery()
        
        let observer = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidUpdate,
            object: query,
            queue: monitorQueue
        ) { [weak self] (notification) in
            guard
                let metadataItems = (notification.userInfo?[NSMetadataQueryUpdateChangedItemsKey] as? [NSMetadataItem]),
                let self
            else {
                return
            }
            guard self.isContinueBackup else {
                self.stopQuery(query: query, continuation: continuation)
                return
            }
            
            for metadataItem in metadataItems {
                let name = metadataItem.value(forAttribute: NSMetadataItemFSNameKey) as? String
                let fileSize = (metadataItem.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value ?? 0
                let percent = (metadataItem.value(forAttribute: NSMetadataUbiquitousItemPercentUploadedKey) as? NSNumber)?.floatValue ?? 0
                let isUploaded = (metadataItem.value(forAttribute: NSMetadataUbiquitousItemIsUploadedKey) as? NSNumber)?.boolValue ?? false
                
                if let fileName = name, fileSize > 0, percent > 0 {
                    let uploadedSize = isUploaded ? fileSize : Int64(Float(fileSize) * percent / 100)
                    self.state.withLock { progress in
                        if progress.monitors[fileName] != nil {
                            progress.monitors[fileName] = uploadedSize
                        }
                    }
                }
            }
            let isUploadFinished = self.state.withLock { progress in
                progress.realUploadedSize = progress.monitors.values.reduce(0, +)
                return progress.uploadedSize >= progress.totalFileSize
            }
            if isUploadFinished {
                self.stopQuery(query: query, continuation: continuation)
            }
        }
        defer {
            monitorQueue.addOperation {
                query.stop()
            }
            NotificationCenter.default.removeObserver(observer)
        }
        
        query.operationQueue = monitorQueue
        query.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        query.valueListAttributes = [ NSMetadataUbiquitousItemPercentUploadedKey,
                                      NSMetadataUbiquitousItemIsUploadingKey,
                                      NSMetadataUbiquitousItemUploadingErrorKey,
                                      NSMetadataUbiquitousItemIsUploadedKey]
        query.predicate = NSPredicate(format: "%K BEGINSWITH[c] %@ && kMDItemContentType != 'public.folder'", NSMetadataItemPathKey, backupUrl.path)
        monitorQueue.addOperation {
            query.start()
        }
        
        if isBackupDatabase {
            copyToCloud(from: databaseURL, destination: databaseCloudURL, isDatabase: true)
        }
        for path in backupPaths {
            guard isContinueBackup else {
                return
            }
            copyToCloud(
                from: client.attachments.chatDirectoryURL.appendingPathComponent(path),
                destination: backupUrl.appendingPathComponent(path),
                isDatabase: false,
            )
        }
        
        progress = state.withLock { progress in
            progress.isBackingUp = false
            return progress
        }
        if progress.uploadedSize < progress.totalFileSize && isContinueBackup {
            for await _ in queryStopped {
                break
            }
            progress = self.progress()
        }
        
        if progress.uploadedSize >= progress.totalFileSize {
            removeOldFiles(backupDir: backupUrl)
            defaults.user[.lastBackupDate] = Date()
            defaults.user[.lastBackupSize] = progress.totalFileSize
            defaults.account[.hasUnfinishedBackup] = false
        }
    }
    
    private func getDatabaseFileSize(databaseURL: URL) async -> Int64 {
        try? await client.userStore { store in
            try await store.performMaintenance(.checkpoint)
        }
        
        let defaults = client.userDefaults
        if defaults.database[.isFTSInitialized] && -defaults.database[.vacuumDate].timeIntervalSinceNow >= 86400 * 14 {
            defaults.database[.vacuumDate] = Date()
            try? await client.userStore { store in
                try await store.performMaintenance(.vacuum)
            }
        }
        return FileManager.default.fileSize(databaseURL.path)
    }
    
    private func stopQuery(query: NSMetadataQuery, continuation: AsyncStream<Void>.Continuation) {
        query.stop()
        continuation.finish()
    }
    
    private func copyToCloud(from: URL, destination: URL, isDatabase: Bool) {
        let tmpFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fileName = destination.lastPathComponent
        state.withLock { $0.monitors[fileName] = 0 }
        do {
            try FileManager.default.copyItem(at: from, to: tmpFile)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.setUbiquitous(true, itemAt: tmpFile, destinationURL: destination)
            let fileSize = from.fileSize
            let cloudFileSize = destination.fileSize
            state.withLock { progress in
                progress.backupSize += fileSize
                if isDatabase {
                    progress.backupTotalSize += cloudFileSize
                    progress.totalFileSize += cloudFileSize
                }
            }
        } catch {
            let fileSize = from.fileSize
            state.withLock { progress in
                if !isDatabase {
                    progress.backupTotalSize -= fileSize
                }
                _ = progress.monitors.removeValue(forKey: fileName)
            }
            if tmpFile.fileExists {
                try? FileManager.default.removeItem(at: tmpFile)
            }
            ErrorReporting.report(error: error)
        }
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
