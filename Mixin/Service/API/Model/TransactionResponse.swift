import Foundation

struct TransactionResponse: Sendable {
    
    let requestID: String
    let transactionHash: String
    let createdAt: String
    let snapshotID: String
    
}

extension TransactionResponse: Decodable {
    
    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case transactionHash = "transaction_hash"
        case createdAt = "created_at"
        case snapshotID = "snapshot_id"
    }
    
}
