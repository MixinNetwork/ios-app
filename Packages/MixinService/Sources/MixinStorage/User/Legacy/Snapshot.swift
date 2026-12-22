import Foundation
import GRDB

public enum SnapshotType: String, CaseIterable, Sendable {
    case raw
    case deposit
    case transfer
    case withdrawal
    case fee
    case rebate
    case pendingDeposit = "pending_deposit"
}

public struct Snapshot: Sendable {
    
    public let snapshotId: String
    public let type: String
    public let assetId: String
    public let amount: String
    public let opponentId: String?
    public let transactionHash: String?
    public let sender: String?
    public let receiver: String?
    public let memo: String?
    public let confirmations: Int?
    public let traceId: String?
    public var createdAt: String
    public let snapshotHash: String?
    public let openingBalance: String
    public let closingBalance: String
    
    public init(
        snapshotId: String,
        type: String,
        assetId: String,
        amount: String,
        transactionHash: String?,
        sender: String?,
        opponentId: String?,
        memo: String?,
        receiver: String?,
        confirmations: Int?,
        traceId: String?,
        createdAt: String,
        snapshotHash: String?,
        openingBalance: String,
        closingBalance: String,
    ) {
        self.snapshotId = snapshotId
        self.type = type
        self.assetId = assetId
        self.amount = amount
        self.transactionHash = transactionHash
        self.sender = sender
        self.opponentId = opponentId
        self.memo = memo
        self.receiver = receiver
        self.confirmations = confirmations
        self.traceId = traceId
        self.createdAt = createdAt
        self.snapshotHash = snapshotHash
        self.openingBalance = openingBalance
        self.closingBalance = closingBalance
    }
    
}

extension Snapshot: Codable, DatabaseColumnConvertible, FetchableRecord {
    
    public enum CodingKeys: String, CodingKey {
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
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        snapshotId = try container.decode(String.self, forKey: .snapshotId)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        assetId = try container.decodeIfPresent(String.self, forKey: .assetId) ?? ""
        amount = try container.decodeIfPresent(String.self, forKey: .amount) ?? ""
        opponentId = try container.decodeIfPresent(String.self, forKey: .opponentId)
        transactionHash = try container.decodeIfPresent(String.self, forKey: .transactionHash)
        sender = try container.decodeIfPresent(String.self, forKey: .sender)
        receiver = try container.decodeIfPresent(String.self, forKey: .receiver)
        memo = try container.decodeIfPresent(String.self, forKey: .memo)
        confirmations = try container.decodeIfPresent(Int.self, forKey: .confirmations)
        traceId = try container.decodeIfPresent(String.self, forKey: .traceId)
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        snapshotHash = try container.decodeIfPresent(String.self, forKey: .snapshotHash)
        openingBalance = try container.decodeIfPresent(String.self, forKey: .openingBalance) ?? ""
        closingBalance = try container.decodeIfPresent(String.self, forKey: .closingBalance) ?? ""
    }
    
}

extension Snapshot: TableRecord, PersistableRecord {
    
    public static let databaseTableName = "snapshots"
    
}

extension Snapshot {
    
    public enum Sort: Sendable {
        case createdAt
        case amount
    }
    
    public enum Filter: Sendable {
        case all
        case deposit
        case transfer
        case withdrawal
        case fee
        case rebate
        case raw
        
        public var snapshotTypes: [SnapshotType] {
            switch self {
            case .all:
                SnapshotType.allCases
            case .deposit:
                [.deposit, .pendingDeposit]
            case .transfer:
                [.transfer]
            case .withdrawal:
                [.withdrawal]
            case .fee:
                [.fee]
            case .rebate:
                [.rebate]
            case .raw:
                [.raw]
            }
        }
    }
    
}
