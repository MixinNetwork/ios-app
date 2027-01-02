import Foundation
import GRDB

extension UserStore.SafeSnapshots {
    
    public static let didSaveNotification = Notification.Name("one.mixin.services.SafeSnapshotDAO.SnapshotDidSave")
    public static let snapshotsUserInfoKey = "s"
    
}

extension UserStore {
    
    public typealias SafeSnapshots = SafeSnapshotsTable<UserStore>
    
    public struct SafeSnapshotsTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func fetch(id snapshotID: String) async throws(Executor.DatabaseFailure) -> SafeSnapshot? {
            try await database.read { db in
                try SafeSnapshot.fetchOne(
                    db,
                    sql: "SELECT * FROM safe_snapshots WHERE snapshot_id = ? LIMIT 1",
                    arguments: [snapshotID],
                )
            }
        }
        
        public func save(_ snapshot: SafeSnapshot) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try snapshot.save(db)
            }
            await MainActor.run {
                NotificationCenter.default.post(
                    name: UserStore.SafeSnapshots.didSaveNotification,
                    object: database,
                    userInfo: [UserStore.SafeSnapshots.snapshotsUserInfoKey: [snapshot]],
                )
            }
        }
        
    }
    
}
