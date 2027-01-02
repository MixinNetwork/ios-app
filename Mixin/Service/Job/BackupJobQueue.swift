import Foundation
import MixinClient
import MixinReporting

@MainActor
final class BackupJobQueue {
    
    private(set) var backupJob: BackupJob?
    private(set) var restoreJob: RestoreJob?
    
    private let client: MixinClient
    private var task: Task<Void, Never>?
    
    init(client: MixinClient) {
        self.client = client
    }
    
    /// Restores pending media before backing up, since a backup removes cloud files that don't exist locally.
    func start(immediately: Bool) {
        guard task == nil else {
            return
        }
        let backupJob = BackupJob(client: client, immediatelyBackup: immediately)
        let restoreJob: RestoreJob?
        if client.userDefaults.account[.canRestoreMedia] {
            restoreJob = RestoreJob(client: client)
            self.restoreJob = restoreJob
        } else {
            restoreJob = nil
            self.backupJob = backupJob
        }
        task = Task { [weak self] in
            if let restoreJob {
                do {
                    try await restoreJob.run()
                } catch {
                    if !MixinClientError.isLifecycleInterruption(error) {
                        ErrorReporting.report(error: error)
                    }
                }
                guard let self else {
                    return
                }
                self.restoreJob = nil
                self.backupJob = backupJob
                NotificationCenter.default.post(name: BackupJob.backupDidChangeNotification, object: self)
            }
            do {
                try await backupJob.run()
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    ErrorReporting.report(error: error)
                }
            }
            guard let self else {
                return
            }
            self.backupJob = nil
            self.task = nil
            NotificationCenter.default.post(name: BackupJob.backupDidChangeNotification, object: self)
        }
    }
    
    func cancel() {
        task?.cancel()
    }
    
}
