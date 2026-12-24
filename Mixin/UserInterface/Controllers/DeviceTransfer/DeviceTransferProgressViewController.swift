import UIKit
import MixinReporting
import Combine
import MixinClient

class DeviceTransferProgressViewController: UIViewController, CheckSessionEnvironmentChild {
    
    enum Remote {
        case phone
        case desktop
    }
    
    enum Connection {
        case cloud
        case server(DeviceTransferServer, Remote)
        case client(DeviceTransferClient, Remote)
    }
    
    @IBOutlet weak var imageView: UIImageView!
    @IBOutlet weak var titleLabel: UILabel!
    @IBOutlet weak var tipLabel: UILabel!
    @IBOutlet weak var progressView: UIProgressView!
    @IBOutlet weak var speedLabel: UILabel!
    
    private let session: SignedInSession
    private let connection: Connection
    
    private var displayAwakeningToken: DisplayAwakener.Token?
    private var stateObserver: AnyCancellable?
    private var keepAlive: ProcessKeepAliveToken?
    
    init(session: SignedInSession, connection: Connection) {
        self.session = session
        self.connection = connection
        let nib = R.nib.deviceTransferProgressView
        super.init(nibName: nib.name, bundle: nib.bundle)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        if let token = displayAwakeningToken {
            DisplayAwakener.shared.release(token: token)
        }
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        session.client.logs.general.info(category: "DeviceTransferProgress", message: "Start transfer: \(connection)")
        view.isUserInteractionEnabled = false
        navigationController?.interactivePopGestureRecognizer?.isEnabled = false
        displayAwakeningToken = DisplayAwakener.shared.retain()
        keepAlive = session.client.acquireDeviceTransferKeepAlive()
        titleLabel.font = .monospacedDigitSystemFont(ofSize: 18, weight: .medium)
        speedLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        switch connection {
        case .cloud:
            imageView.image = R.image.setting.ic_restore_cloud()
            titleLabel.text = R.string.localizable.restoring_chat_progress("0")
            tipLabel.text = R.string.localizable.restore_chat_history_hint()
            restoreFromCloud()
        case let .server(server, remote):
            switch remote {
            case .phone:
                imageView.image = R.image.setting.ic_transfer_phone()
            case .desktop:
                imageView.image = R.image.setting.ic_transfer_phone()
            }
            titleLabel.text = R.string.localizable.transferring_chat_progress("0")
            tipLabel.text = R.string.localizable.not_turn_off_screen_hint()
            stateObserver = server.$state
                .receive(on: DispatchQueue.main)
                .sink { [weak self] state in
                    self?.serverStateDidChange(state)
                }
        case let .client(client, remote):
            switch remote {
            case .phone:
                imageView.image = R.image.setting.ic_transfer_phone()
            case .desktop:
                imageView.image = R.image.setting.ic_restore_desktop()
            }
            titleLabel.text = R.string.localizable.restoring_chat_progress("0")
            tipLabel.text = R.string.localizable.not_turn_off_screen_hint()
            stateObserver = client.$state
                .receive(on: DispatchQueue.main)
                .sink { [weak self] state in
                    self?.clientStateDidChange(state)
                }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }
    
    private func transferFailed(hint: String) {
        keepAlive?.release()
        switch connection {
        case .server(_, .phone):
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            alert(hint) { _ in
                self.navigationController?.popViewController(animated: true)
                self.session.client.logs.general.info(category: "DeviceTransferProgress", message: "\(self.connection) failed and popped")
            }
        case .server(_, .desktop):
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            alert(hint) { _ in
                self.navigationController?.popViewController(animated: true)
                self.session.client.logs.general.info(category: "DeviceTransferProgress", message: "\(self.connection) failed and popped")
            }
        case .client(_, .phone):
            alert(hint) { _ in
                self.navigationController?.popToRootViewController(animated: true)
                self.session.client.logs.general.info(category: "DeviceTransferProgress", message: "\(self.connection) failed and popped")
            }
        case .cloud:
            alert(hint) { _ in
                // The databases may require an upgrade before trying again
                self.checkSessionEnvironmentAgain()
            }
        case .client(_, .desktop):
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            alert(hint) { _ in
                self.navigationController?.popViewController(animated: true)
                self.session.client.logs.general.info(category: "DeviceTransferProgress", message: "\(self.connection) failed and popped")
            }
        }
    }
    
    private func transferSucceeded(hint: String = "") {
        keepAlive?.release()
        switch connection {
        case .server(_, .phone):
            alert(hint) { _ in
                Task { @MainActor in
                    try? await self.session.client.signOut(reason: .userInitiated)
                }
            }
        case .server(_, .desktop):
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            alert(hint) { _ in
                self.navigationController?.popToRootViewController(animated: true)
            }
        case .client(_, .desktop):
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            alert(hint) { _ in
                self.navigationController?.popToRootViewController(animated: true)
            }
        case .client(_, .phone):
            let client = session.client
            client.userDefaults.account[.canRestoreFromPhone] = false
            client.userDefaults.user[.isCircleSynchronized] = false
            Task { @MainActor in
                await self.setNeedsFTSInitialization()
                self.checkSessionEnvironmentAgain()
            }
        case .cloud:
            let client = session.client
            client.userDefaults.account[.canRestoreFromPhone] = false
            client.userDefaults.account[.canRestoreMedia] = true
            client.userDefaults.user[.isCircleSynchronized] = false
            // Outputs in the backup are removed with other login states, after the upgrade
            checkSessionEnvironmentAgain()
        }
    }
    
    private func setNeedsFTSInitialization() async {
        let client = session.client
        do {
            try await client.userStore { store in
                try await store.setNeedsFTSInitialization()
            }
        } catch {
            client.logs.general.error(category: "DeviceTransferProgress", message: "Failed to reset FTS: \(error)")
        }
    }
    
}

// MARK: - State Handling
extension DeviceTransferProgressViewController {
    
    private func serverStateDidChange(_ state: DeviceTransferServer.State) {
        switch state {
        case .idle, .listening:
            session.client.logs.general.error(category: "DeviceTransferProgress", message: "Invalid state: \(state)")
        case let .transfer(progress, speed):
            updateTitleLabel(with: progress, speed: speed)
        case let .closed(reason):
            handleConnectionClosing(reason: reason)
        }
    }
    
    private func clientStateDidChange(_ state: DeviceTransferClient.State) {
        switch state {
        case .idle:
            session.client.logs.general.warning(category: "DeviceTransferProgress", message: "Invalid state: \(state)")
        case let .transfer(progress, speed):
            updateTitleLabel(with: progress, speed: speed)
        case let .closed(reason):
            handleConnectionClosing(reason: reason)
        }
    }
    
    private func updateTitleLabel(with transferProgress: Double, speed: String) {
        let progress = String(format: "%.2f", transferProgress)
        switch connection {
        case .server:
            titleLabel.text = R.string.localizable.transferring_chat_progress(progress)
        case .client:
            titleLabel.text = R.string.localizable.restoring_chat_progress(progress)
        case .cloud:
            break
        }
        progressView.progress = Float(transferProgress / 100)
        speedLabel.text = speed
    }
    
    private func handleConnectionClosing(reason: DeviceTransferClosedReason) {
        switch reason {
        case .finished:
            let hint: String
            switch connection {
            case .server:
                hint = R.string.localizable.transfer_completed()
            case .client:
                hint = R.string.localizable.restore_completed()
            case .cloud:
                return
            }
            titleLabel.text = hint
            progressView.progress = 1
            transferSucceeded(hint: hint)
            speedLabel.isHidden = true
            stateObserver?.cancel()
            session.client.logs.general.info(category: "DeviceTransferProgress", message: "Transfer succeeded")
        case .exception(let error):
            let hint = R.string.localizable.device_transfer_failed()
            titleLabel.text = hint
            transferFailed(hint: hint)
            speedLabel.isHidden = true
            stateObserver?.cancel()
            session.client.logs.general.error(category: "DeviceTransferProgress", message: "Transfer failed: \(error)")
        }
    }
    
}

// MARK: - Cloud Worker
extension DeviceTransferProgressViewController {
    
    private func restoreFromCloud() {
        let client = session.client
        let identityNumber = client.identityNumber
        DispatchQueue.global().async {
            guard FileManager.default.ubiquityIdentityToken != nil else {
                return
            }
            guard let backupDir = backupURL(identityNumber: identityNumber) else {
                return
            }
            var cloudURL = backupDir.appendingPathComponent(backupDatabaseName)
            if !cloudURL.isStoredCloud {
                cloudURL = backupDir.appendingPathComponent("mixin.backup.db")
            }
            guard cloudURL.isStoredCloud else {
                self.session.client.logs.general.info(category: "DeviceTransferProgress", message: "Restore from icloud, Missing file: \(cloudURL.suffix(base: backupDir))")
                ErrorReporting.report(error: MixinError.missingBackup)
                return
            }
            do {
                if !cloudURL.isDownloaded {
                    try self.downloadFromCloud(cloudURL: cloudURL, progress: { (progress) in
                        self.progressView.progress = progress
                        self.titleLabel.text = R.string.localizable.restoring_chat_progress(String(format: "%.1f", progress))
                    })
                } else {
                    self.session.client.logs.general.info(category: "DeviceTransferProgress", message: "Restore from icloud, file not downloaded: \(cloudURL.suffix(base: backupDir))")
                }
            } catch {
                self.restorationFromCloudFailed(error: error, cloudURL: cloudURL, backupDirectory: backupDir)
                return
            }
            Task { @MainActor [cloudURL] in
                do {
                    try await client.replaceUserDatabase(withBackupAt: cloudURL)
                    self.transferSucceeded()
                } catch {
                    self.restorationFromCloudFailed(error: error, cloudURL: cloudURL, backupDirectory: backupDir)
                }
            }
        }
    }
    
    private nonisolated func restorationFromCloudFailed(error: any Error, cloudURL: URL, backupDirectory: URL) {
        DispatchQueue.main.async {
            self.session.client.logs.general.error(category: "DeviceTransferProgress", message: "Restore from icloud, restoration at: \(cloudURL.suffix(base: backupDirectory)), failed for: \(error)")
            self.transferFailed(hint: R.string.localizable.restore_chat_history_failed())
        }
        ErrorReporting.report(error: error)
    }
    
    private func downloadFromCloud(cloudURL: URL, progress: @escaping (Float) -> Void) throws {
        guard !cloudURL.isDownloaded else {
            progress(1)
            return
        }
        try FileManager.default.startDownloadingUbiquitousItem(at: cloudURL)
        
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        query.predicate = NSPredicate(format: "%K LIKE[CD] %@", NSMetadataItemPathKey, cloudURL.path)
        query.valueListAttributes = [NSMetadataUbiquitousItemPercentDownloadedKey,
                                     NSMetadataUbiquitousItemDownloadingStatusKey]
        
        let semaphore = DispatchSemaphore(value: 0)
        let observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidUpdate, object: nil, queue: .main) { (notification) in
            guard let metadataItem = (notification.userInfo?[NSMetadataQueryUpdateChangedItemsKey] as? [NSMetadataItem])?.first else {
                return
            }
            
            if let percent = metadataItem.value(forAttribute: NSMetadataUbiquitousItemPercentDownloadedKey) as? Double, percent > 1 {
                progress(Float(percent) / 100)
            }
            if let status = metadataItem.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String {
                guard status == NSMetadataUbiquitousItemDownloadingStatusCurrent else {
                    return
                }
                query.stop()
                semaphore.signal()
            }
        }
        DispatchQueue.main.async {
            query.start()
        }
        semaphore.wait()
        NotificationCenter.default.removeObserver(observer)
    }
    
}

// MARK: - Log
extension DeviceTransferProgressViewController {
    
    @objc private func applicationDidEnterBackground() {
        session.client.logs.general.info(category: "DeviceTransferProgress", message: "Did enter background")
    }
    
}
