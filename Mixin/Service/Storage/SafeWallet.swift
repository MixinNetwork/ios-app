import Foundation
import GRDB
import MixinClient

struct SafeWallet: Codable, Sendable {
    
    enum CodingKeys: String, CodingKey {
        case walletID = "wallet_id"
        case name = "name"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case role = "role"
        case chainID = "chain_id"
        case address = "address"
        case uri = "uri"
    }
    
    let walletID: String
    let name: String
    let createdAt: String
    let updatedAt: String
    let role: UnknownableEnum<SafeRole>
    let chainID: String
    let address: String
    let uri: String
    
    init?(account: SafeAccount) {
        let chainID: String
        switch account.chainID {
        case 1:
            chainID = ChainID.bitcoin
        case 2:
            chainID = ChainID.ethereum
        case 5:
            chainID = ChainID.litecoin
        case 6:
            chainID = ChainID.polygon
        default:
            return nil
        }
        
        self.walletID = account.accountID
        self.name = account.name
        self.createdAt = account.createdAt
        self.updatedAt = DateFormatter.responseConvention.string(from: Date())
        self.role = .init(rawValue: account.role)
        self.chainID = chainID
        self.address = account.address
        self.uri = account.uri
    }
    
}

extension SafeWallet: FetchableRecord, PersistableRecord, DatabaseColumnConvertible {
    
    static let databaseTableName = "safe_wallets"
    
}
