import MixinStorage

struct SafePendingDeposit: Decodable, Sendable {
    
    let id: String
    let assetID: String
    let transactionHash: String
    let amount: String
    let confirmations: Int
    let createdAt: String
    let destination: String
    let tag: String?
    
    enum CodingKeys: String, CodingKey {
        case id = "deposit_id"
        case assetID = "asset_id"
        case transactionHash = "transaction_hash"
        case amount
        case confirmations
        case createdAt = "created_at"
        case destination
        case tag
    }
    
}

extension SafeSnapshot {
    
    init(pendingDeposit deposit: SafePendingDeposit, userID: String) {
        self.init(
            snapshotID: deposit.id,
            type: SnapshotType.pending.rawValue,
            assetID: deposit.assetID,
            amount: deposit.amount,
            userID: userID,
            opponentID: "",
            memo: "",
            transactionHash: "",
            createdAt: deposit.createdAt,
            traceID: "",
            confirmations: deposit.confirmations,
            openingBalance: nil,
            closingBalance: nil,
            deposit: .init(hash: deposit.transactionHash, sender: ""),
            withdrawal: nil,
            inscriptionHash: nil,
        )
    }
    
}
