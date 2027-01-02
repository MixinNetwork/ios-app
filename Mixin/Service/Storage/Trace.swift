import Foundation
import GRDB
import MixinClient

struct Trace: Sendable {
    
    let traceId: String
    let assetId: String
    let amount: String
    let opponentId: String?
    let destination: String?
    let tag: String?
    let snapshotId: String?
    let createdAt: String
    
}

extension Trace: Codable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case traceId = "trace_id"
        case assetId = "asset_id"
        case amount
        case opponentId = "opponent_id"
        case destination
        case tag
        case snapshotId = "snapshot_id"
        case createdAt = "created_at"
    }
    
}

extension Trace: TableRecord, PersistableRecord {
    
    static let databaseTableName = "traces"
    
}
