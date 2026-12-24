import Foundation
import GRDB
import MixinFoundation

public struct SafeSnapshot: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public enum SnapshotType: String, Sendable {
        case snapshot
        case transaction
        case pending
        case withdrawal
    }
    
    public static let databaseTableName = "safe_snapshots"
    public static let persistenceConflictPolicy = PersistenceConflictPolicy(
        insert: .replace,
        update: .replace,
    )
    
    public let snapshotID: String
    public let type: String
    public let assetID: String
    public let amount: String
    public let userID: String
    public let opponentID: String
    public let memo: String
    public let transactionHash: String
    public let createdAt: String
    public let traceID: String?
    public let confirmations: Int?
    public let openingBalance: String?
    public let closingBalance: String?
    public package(set) var deposit: Deposit?
    public let withdrawal: Withdrawal?
    public let inscriptionHash: String?
    
    public init(
        snapshotID: String,
        type: String,
        assetID: String,
        amount: String,
        userID: String,
        opponentID: String,
        memo: String,
        transactionHash: String,
        createdAt: String,
        traceID: String?,
        confirmations: Int?,
        openingBalance: String?,
        closingBalance: String?,
        deposit: Deposit?,
        withdrawal: Withdrawal?,
        inscriptionHash: String?,
    ) {
        self.snapshotID = snapshotID
        self.type = type
        self.assetID = assetID
        self.amount = amount
        self.userID = userID
        self.opponentID = opponentID
        self.memo = memo
        self.transactionHash = transactionHash
        self.createdAt = createdAt
        self.traceID = traceID
        self.confirmations = confirmations
        self.openingBalance = openingBalance
        self.closingBalance = closingBalance
        self.deposit = deposit
        self.withdrawal = withdrawal
        self.inscriptionHash = inscriptionHash
    }
    
    public init(
        type: SnapshotType,
        assetID: String,
        amount: String,
        userID: String,
        opponentID: String,
        memo: String,
        transactionHash: String,
        createdAt: String,
        traceID: String,
        inscriptionHash: String?,
        withdrawal: Withdrawal?,
    ) {
        self.init(
            snapshotID: UUID.uniqueObjectIDString("\(userID):\(transactionHash)"),
            type: type.rawValue,
            assetID: assetID,
            amount: amount,
            userID: userID,
            opponentID: opponentID,
            memo: memo,
            transactionHash: transactionHash,
            createdAt: createdAt,
            traceID: traceID,
            confirmations: nil,
            openingBalance: nil,
            closingBalance: nil,
            deposit: nil,
            withdrawal: withdrawal,
            inscriptionHash: inscriptionHash,
        )
    }
    
    public enum CodingKeys: String, CodingKey {
        case snapshotID = "snapshot_id"
        case type
        case assetID = "asset_id"
        case amount
        case userID = "user_id"
        case opponentID = "opponent_id"
        case memo
        case transactionHash = "transaction_hash"
        case createdAt = "created_at"
        case traceID = "trace_id"
        case confirmations
        case openingBalance = "opening_balance"
        case closingBalance = "closing_balance"
        case deposit
        case withdrawal
        case inscriptionHash = "inscription_hash"
    }
    
}

extension SafeSnapshot {
    
    public struct Deposit: Sendable, Equatable, Codable {
        
        public let hash: String
        public let sender: String
        
        public init(hash: String, sender: String) {
            self.hash = hash
            self.sender = sender
        }
        
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.hash = try container.decode(String.self, forKey: .hash)
            self.sender = try container.decodeIfPresent(String.self, forKey: .sender) ?? ""
        }
        
        private enum CodingKeys: String, CodingKey {
            case hash = "deposit_hash"
            case sender
        }
        
    }
    
    public struct Withdrawal: Sendable, Equatable, Codable {
        
        public let hash: String
        public let receiver: String
        
        public init(hash: String, receiver: String) {
            self.hash = hash
            self.receiver = receiver
        }
        
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.hash = try container.decode(String.self, forKey: .hash)
            self.receiver = try container.decodeIfPresent(String.self, forKey: .receiver) ?? ""
        }
        
        private enum CodingKeys: String, CodingKey {
            case hash = "withdrawal_hash"
            case receiver
        }
        
    }
    
}
