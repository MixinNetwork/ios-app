import Foundation
import MixinClient

struct SyncSafeSnapshotTask: WalletTask {
    
    let key = "sync-safe-snapshots"
    
    func run(in session: SignedInSession) async throws {
        let client = session.client
        let limit = 300
        var offset: String? = try await client.properties.value(forKey: .snapshotOffset)
        while true {
            let snapshots = try await client.http.safeSnapshots(offset: offset, limit: limit)
            try Task.checkCancellation()
            guard let next = snapshots.last?.createdAt else {
                break
            }
            try await client.saveSnapshotPage(snapshots)
            guard snapshots.count == limit, next != offset else {
                break
            }
            offset = next
        }
    }
    
}
