import Foundation
import MixinFoundation
import GRDB

struct DeviceTransferSnapshot: FetchableRecord, PersistableRecord, Sendable {
    
    static let databaseTableName = "snapshots"
    
    let snapshotId: String
    let type: String
    let assetId: String
    let amount: String
    let opponentId: String?
    let transactionHash: String?
    let sender: String?
    let receiver: String?
    let memo: String?
    let confirmations: Int?
    let traceId: String?
    let createdAt: String
    let snapshotHash: String?
    let openingBalance: String?
    let closingBalance: String?
    
    func encode(to container: inout PersistenceContainer) throws {
        container["snapshot_id"] = snapshotId
        container["type"] = type
        container["asset_id"] = assetId
        container["amount"] = amount
        container["opponent_id"] = opponentId
        container["transaction_hash"] = transactionHash
        container["sender"] = sender
        container["receiver"] = receiver
        container["memo"] = memo
        container["confirmations"] = confirmations
        container["trace_id"] = traceId
        container["created_at"] = createdAt
        container["snapshot_hash"] = snapshotHash
        container["opening_balance"] = openingBalance ?? ""
        container["closing_balance"] = closingBalance ?? ""
    }
    
}

extension DeviceTransferSnapshot: DeviceTransferRecord {
    
    enum CodingKeys: String, CodingKey {
        case snapshotId = "snapshot_id"
        case type
        case assetId = "asset_id"
        case amount
        case opponentId = "opponent_id"
        case transactionHash = "transaction_hash"
        case sender
        case receiver
        case memo
        case confirmations
        case traceId = "trace_id"
        case createdAt = "created_at"
        case snapshotHash = "snapshot_hash"
        case openingBalance = "opening_balance"
        case closingBalance = "closing_balance"
    }
    
}
