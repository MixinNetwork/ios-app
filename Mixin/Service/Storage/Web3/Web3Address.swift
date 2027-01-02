import Foundation
import GRDB
import MixinStorage

struct Web3Address: Sendable {
    
    let addressID: String
    let walletID: String
    let path: String?
    let chainID: String
    let destination: String
    let createdAt: String
    
    init(
        addressID: String, walletID: String, path: String,
        chainID: String, destination: String, createdAt: String
    ) {
        self.addressID = addressID
        self.walletID = walletID
        self.path = path
        self.chainID = chainID
        self.destination = destination
        self.createdAt = createdAt
    }
    
}

extension Web3Address: Codable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case addressID = "address_id"
        case walletID = "wallet_id"
        case path
        case chainID = "chain_id"
        case destination
        case createdAt = "created_at"
    }
    
}

extension Web3Address: TableRecord, PersistableRecord {
    
    static let databaseTableName = "addresses"
    
}
