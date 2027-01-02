import UIKit
import MixinClient

class BackupViewController: SettingsTableViewController {
    
    private let session: SignedInSession
    
    private let backupActionRow = SettingsRow(title: R.string.localizable.start_backup())
    private lazy var backupFilesRow = SettingsRow(title: R.string.localizable.include_files(),
                                             accessory: .switch(isOn: session.client.userDefaults.user[.backupFiles]))
    private lazy var backupVideosRow = SettingsRow(title: R.string.localizable.include_videos(),
                                              accessory: .switch(isOn: session.client.userDefaults.user[.backupVideos]))
    
    private lazy var dataSource = SettingsDataSource(sections: [
        SettingsSection(rows: [backupActionRow]),
        SettingsSection(footer: R.string.localizable.auto_back_up_hint(), rows: [
            SettingsRow(title: R.string.localizable.auto_backup(),
                        subtitle: nil,
                        accessory: .disclosure),
            backupFilesRow,
            backupVideosRow
        ])
    ])
    
    private lazy var autoBackupFrequencyController: UIAlertController = {
        let controller = UIAlertController(title: R.string.localizable.auto_backup(), message: R.string.localizable.auto_back_up_hint(), preferredStyle: .actionSheet)
        controller.addAction(UIAlertAction(title: R.string.localizable.daily(), style: .default, handler: { [weak self] (_) in
            self?.session.client.userDefaults.user[.autoBackupRawValue] = AutoBackup.daily.rawValue
            self?.updateAutoBackupSubtitle()
        }))
        controller.addAction(UIAlertAction(title: R.string.localizable.weekly(), style: .default, handler: { [weak self] (_) in
            self?.session.client.userDefaults.user[.autoBackupRawValue] = AutoBackup.weekly.rawValue
            self?.updateAutoBackupSubtitle()
        }))
        controller.addAction(UIAlertAction(title: R.string.localizable.monthly(), style: .default, handler: { [weak self] (_) in
            self?.session.client.userDefaults.user[.autoBackupRawValue] = AutoBackup.monthly.rawValue
            self?.updateAutoBackupSubtitle()
        }))
        controller.addAction(UIAlertAction(title: R.string.localizable.off(), style: .default, handler: { [weak self] (_) in
            self?.session.client.userDefaults.user[.autoBackupRawValue] = AutoBackup.off.rawValue
            self?.updateAutoBackupSubtitle()
        }))
        controller.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        return controller
    }()
    
    private lazy var lastBackupDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
    
    private weak var timer: Timer?
    private var reportRecognizer: UILongPressGestureRecognizer!
    
    init(session: SignedInSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        timer?.invalidate()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        let titleView = NavigationTitleView(title: R.string.localizable.chat_backup())
        navigationItem.titleView = titleView
        tableView.tableHeaderView = R.nib.backupTableHeaderView(withOwner: nil)
        updateAutoBackupSubtitle()
        updateActionSectionFooter()
        dataSource.tableViewDelegate = self
        dataSource.tableView = tableView
        
        let center = NotificationCenter.default
        center.addObserver(self,
                           selector: #selector(updateBackupFiles),
                           name: SettingsRow.accessoryDidChangeNotification,
                           object: backupFilesRow)
        center.addObserver(self,
                           selector: #selector(updateBackupVideos),
                           name: SettingsRow.accessoryDidChangeNotification,
                           object: backupVideosRow)
        center.addObserver(self,
                           selector: #selector(backupChanged),
                           name: BackupJob.backupDidChangeNotification,
                           object: session.backups)
        
        if session.backups.backupJob != nil || session.backups.restoreJob != nil {
            updateTableForBackingUp()
        } else if let backupDir = BackupJob.directory(identityNumber: session.client.identityNumber), !backupDir.isStoredCloud {
            session.client.userDefaults.user[.lastBackupDate] = nil
            session.client.userDefaults.user[.lastBackupSize] = nil
        }
        
        reportRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(showReportMenuAction))
        reportRecognizer.minimumPressDuration = 2
        titleView.isUserInteractionEnabled = true
        titleView.addGestureRecognizer(reportRecognizer)
    }
    
    @objc func backupChanged() {
        timer?.invalidate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard self.session.backups.backupJob == nil && self.session.backups.restoreJob == nil else {
                // Backup starts right after the restoration
                self.updateTableForBackingUp()
                return
            }
            self.updateActionSectionFooter()
            self.backupActionRow.accessory = .none
            self.backupActionRow.title = R.string.localizable.start_backup()
            if case let .switch(isOn, _) = self.backupFilesRow.accessory {
                self.backupFilesRow.accessory = .switch(isOn: isOn, isEnabled: true)
            }
            if case let .switch(isOn, _) = self.backupVideosRow.accessory {
                self.backupVideosRow.accessory = .switch(isOn: isOn, isEnabled: true)
            }
        }
    }
    
    @objc func updateBackupFiles(_ notification: Notification) {
        guard case let .switch(isOn, _) = backupFilesRow.accessory else {
            return
        }
        session.client.userDefaults.user[.backupFiles] = isOn
    }
    
    @objc func updateBackupVideos(_ notification: Notification) {
        guard case let .switch(isOn, _) = backupVideosRow.accessory else {
            return
        }
        session.client.userDefaults.user[.backupVideos] = isOn
    }
    
}

extension BackupViewController: UITableViewDelegate {
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 && indexPath.row == 0 {
            if session.backups.backupJob == nil && session.backups.restoreJob == nil {
                session.backups.start(immediately: true)
            }
            updateTableForBackingUp()
        } else if indexPath.section == 1 && indexPath.row == 0 {
            present(autoBackupFrequencyController, animated: true, completion: nil)
        }
    }
    
}

extension BackupViewController {
    
    private func updateAutoBackupSubtitle() {
        let indexPath = IndexPath(row: 0, section: 1)
        let row = dataSource.row(at: indexPath)
        let subtitle = switch AutoBackup(rawValue: session.client.userDefaults.user[.autoBackupRawValue]) ?? .off {
        case .daily:
            R.string.localizable.daily()
        case .weekly:
            R.string.localizable.weekly()
        case .monthly:
            R.string.localizable.monthly()
        case .off:
            R.string.localizable.off()
        }
        row.subtitle = .text(subtitle)
    }
    
    private func updateActionSectionFooter() {
        let text: String?
        if let backupJob = session.backups.backupJob?.progress() {
            if backupJob.isBackingUp {
                if backupJob.backupSize == 0 {
                    text = R.string.localizable.preparing()
                } else {
                    let progress = NumberFormatter.simplePercentage.stringFormat(value: Float64(backupJob.backupSize) / Float64(backupJob.backupTotalSize))
                    text = R.string.localizable.preparing_progress(progress)
                }
            } else if backupJob.uploadedSize == 0 {
                text = R.string.localizable.uploading()
            } else {
                let uploadedSize = backupJob.uploadedSize
                let totalFileSize = backupJob.totalFileSize
                let uploadProgress = NumberFormatter.simplePercentage.stringFormat(value: Float64(uploadedSize) / Float64(totalFileSize))
                text = R.string.localizable.uploading_progress(uploadedSize.sizeRepresentation(), totalFileSize.sizeRepresentation(), uploadProgress)
            }
        } else if let restoreJob = session.backups.restoreJob {
            text = R.string.localizable.restoring_progress(NumberFormatter.simplePercentage.stringFormat(value: restoreJob.progress()))
        } else {
            if let size = session.client.userDefaults.user[.lastBackupSize], let date = session.client.userDefaults.user[.lastBackupDate] {
                text = R.string.localizable.last_backup_hint(lastBackupDateFormatter.string(from: date), size.sizeRepresentation())
            } else {
                text = nil
            }
        }
        dataSource.sections[0].footer = text
    }
    
    private func updateTableForBackingUp() {
        backupActionRow.accessory = .busy
        backupActionRow.title = if session.backups.restoreJob != nil {
            R.string.localizable.restoring()
        } else {
            R.string.localizable.backing_up()
        }
        if case let .switch(isOn, _) = backupFilesRow.accessory {
            backupFilesRow.accessory = .switch(isOn: isOn, isEnabled: false)
        }
        if case let .switch(isOn, _) = backupVideosRow.accessory {
            backupVideosRow.accessory = .switch(isOn: isOn, isEnabled: false)
        }
        updateActionSectionFooter()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true, block: { [weak self] (timer) in
            self?.updateActionSectionFooter()
        })
    }
    
}

extension BackupViewController {
    
    @objc func showReportMenuAction() {
        let alc = UIAlertController(title: R.string.localizable.report_title(), message: session.client.container.userDatabaseURL(identityNumber: session.client.identityNumber).fileSize.sizeRepresentation(), preferredStyle: .actionSheet)
        alc.addAction(UIAlertAction(title: R.string.localizable.send_to_developer(), style: .default, handler: { (_) in
            self.report()
        }))
        alc.addAction(UIAlertAction(title: R.string.localizable.compress_database(), style: .default, handler: { _ in self.maintainDatabase(compress: true) }))
        alc.addAction(UIAlertAction(title: R.string.localizable.optimize_database(), style: .default, handler: { _ in self.maintainDatabase(compress: false) }))
        alc.addAction(UIAlertAction(title: R.string.localizable.cancel(), style: .cancel, handler: nil))
        self.present(alc, animated: true, completion: nil)
    }
    
    private func maintainDatabase(compress: Bool) {
        let hud = Hud()
        hud.show(style: .busy, text: "")
        Task { [client = session.client] in
            let logger = client.logs.database
            let category = compress ? "DB Compressor" : "DB Optimizer"
            let url = client.container.userDatabaseURL(identityNumber: client.identityNumber)
            do {
                logger.info(category: category, message: "Starting, size: \(url.fileSize)")
                try await client.userStore { store in
                    try await store.performMaintenance(compress ? .vacuum : .analyze)
                }
                logger.info(category: category, message: "Finished, size: \(url.fileSize)")
                hud.set(style: .notification, text: compress ? R.string.localizable.compressed() : R.string.localizable.optimized())
            } catch {
                hud.set(style: .error, text: R.string.localizable.operation_failed())
                logger.error(category: category, message: "\(error)")
            }
            hud.scheduleAutoHidden()
        }
    }
    
    private func report() {
        let client = session.client
        client.runTaskIgnoringLifecycleInterruption(category: "BackupViewController") { [weak self, client] in
            let developerIdentityNumber = client.identityNumber == "762532" ? "31911" : "762532"
            let localID = try await client.users.fetchUserIDs(identityNumbers: [developerIdentityNumber]).first
            let developerID: String
            if let localID {
                developerID = localID
            } else {
                let response = try await client.http.searchUser(keyword: developerIdentityNumber)
                try await client.users.upsertProfiles([response])
                developerID = response.userID
            }
            guard let developer = try await client.users.fetchItem(id: developerID) else {
                return
            }
            let userID = developer.userId
            let base = client.container.documentsURL
            let log = await Task.detached {
                Self.debugCloudFiles(baseDir: base, parentDir: base).joined(separator: "\n")
            }.value
            client.logs.general.info(category: "BackupViewController", message: "\n\(base.path)\n" + log)
            let database = client.container.userDatabaseURL(identityNumber: client.identityNumber)
            client.logs.database.info(category: "BackupViewController", message: "mixin.db size: \(database.fileSize)")
            let developConversationId = UUID.uniqueObjectIDString(min(userID, client.userID) + max(userID, client.userID))
            let url = try await ConversationViewController.exportLogs(client: client, conversationID: developConversationId)
            guard let targetUrl = client.attachments.fileURL(for: .files, filename: url.lastPathComponent) else {
                return
            }
            do {
                try FileManager.default.createDirectoryIfNotExists(at: targetUrl.deletingLastPathComponent())
                try FileManager.default.copyItem(at: url, to: targetUrl)
                try FileManager.default.removeItem(at: url)
            } catch {
                return
            }
            guard targetUrl.fileSize > 0 else {
                return
            }
            
            var message = Message(
                messageID: UUID().uuidString.lowercased(),
                conversationID: developConversationId,
                userID: client.userID,
                category: MessageCategory.plainData.rawValue,
                content: nil,
                createdAt: Date().rfc3339String(),
            )
            message.name = url.lastPathComponent
            message.mediaSize = targetUrl.fileSize
            message.mediaMimeType = "application/zip"
            message.mediaURL = url.lastPathComponent
            message.mediaStatus = MediaStatus.pending.rawValue
            
            try await client.enqueueMessage(
                message,
                children: nil,
                owner: developer,
                isGroup: false,
                silent: false,
                expireIn: 0,
            )
            guard let self else {
                return
            }
            let controller = ConversationViewController.instance(session: session, ownerUser: developer)
            navigationController?.pushViewController(afterRoot: controller)
        }
    }
    
    nonisolated private static func debugCloudFiles(baseDir: URL, parentDir: URL) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: parentDir.path)) ?? []
        var dirs = [String]()
        
        for file in files {
            let url = parentDir.appendingPathComponent(file)
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                dirs.append("[Local][\(url.suffix(base: baseDir))] \(files.count) child files")
                dirs += debugCloudFiles(baseDir: baseDir, parentDir: url)
            } else if file.contains("mixin.db") {
                dirs.append("[Local][\(url.suffix(base: baseDir))] file size:\(url.fileSize.sizeRepresentation())")
            }
        }
        
        return dirs
    }
}
