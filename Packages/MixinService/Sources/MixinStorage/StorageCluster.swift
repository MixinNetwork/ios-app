import Foundation
import GRDB
import MixinFoundation

public struct StorageCluster: Sendable {
    
    public let signalStore: SignalStore
    public let userStore: UserStore
    public let stagingStore: StagingStore
    
    package let lease: ExclusiveLease
    package let userDefaults: AccountUserDefaults
    
    package init(
        container: AppGroupContainer,
        identityNumber: String,
        lease: ExclusiveLease,
        userDefaults: AccountUserDefaults,
        migrationPolicy: DatabaseMigrationPolicy,
        onFatalError: (@Sendable (StorageError) -> Void)?,
    ) throws(StorageError) {
        let profile = lease.profile
        guard lease.isActive else {
            throw .sessionClosed
        }
        if migrationPolicy == .migrate {
            guard profile == .mainApp else {
                throw .migrationRequiredInMainApp
            }
            guard lease.storageMode == .exclusive else {
                throw .exclusiveStorageRequired
            }
        }
        let userDatabaseURL = container.userDatabaseURL(identityNumber: identityNumber)
        let taskDatabaseURL = container.taskDatabaseURL(identityNumber: identityNumber)
        let needsRebuild = userDefaults.user.read(.needsRebuildDatabase)
        if migrationPolicy == .requireUpToDate {
            let version = userDefaults.user.read(.localVersion)
            guard version >= AppGroupUserDefaults.User.currentVersion, !needsRebuild else {
                throw .migrationRequiredInMainApp
            }
        }
        let markNeedsRebuild: @Sendable (StorageError) -> Void = { error in
            guard lease.isActive else {
                return
            }
            if error.requiresDatabaseRebuild {
                userDefaults.user.write(true, for: .needsRebuildDatabase)
            }
            onFatalError?(error)
        }
        let signalStore = try SignalStore(
            databaseURL: container.signalDatabaseURL,
            lease: lease,
            migrationPolicy: migrationPolicy,
        )
        let userStore: UserStore
        do {
            userStore = try UserStore(
                databaseURL: userDatabaseURL,
                groupIconsURL: container.groupIconsURL(identityNumber: identityNumber),
                lease: lease,
                userDefaults: userDefaults,
                identityNumber: identityNumber,
                migrationPolicy: migrationPolicy,
                needsRebuild: migrationPolicy == .migrate && needsRebuild,
                onFatalError: migrationPolicy == .readOnly ? nil : markNeedsRebuild,
            )
        } catch {
            try? signalStore.close()
            throw error
        }
        let stagingStore: StagingStore
        do {
            stagingStore = try StagingStore(
                databaseURL: taskDatabaseURL,
                lease: lease,
                migrationPolicy: migrationPolicy,
                needsRebuild: migrationPolicy == .migrate && needsRebuild,
                onFatalError: migrationPolicy == .readOnly ? nil : markNeedsRebuild,
            )
        } catch {
            try? userStore.close()
            try? signalStore.close()
            throw error
        }
        self.lease = lease
        self.userDefaults = userDefaults
        self.signalStore = signalStore
        self.userStore = userStore
        self.stagingStore = stagingStore
    }
    
    package func close() throws(StorageError) {
        var firstError: StorageError?
        do {
            try stagingStore.close()
        } catch {
            firstError = firstError ?? error
        }
        do {
            try userStore.close()
        } catch {
            firstError = firstError ?? error
        }
        do {
            try signalStore.close()
        } catch {
            firstError = firstError ?? error
        }
        if let firstError {
            throw firstError
        }
    }
    
    package static func postSuspendNotification() {
        NotificationCenter.default.post(name: Database.suspendNotification, object: nil)
    }
    
    package static func postResumeNotification() {
        NotificationCenter.default.post(name: Database.resumeNotification, object: nil)
    }
    
}
