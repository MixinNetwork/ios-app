import Foundation
import GRDB
import MixinClient

final class Web3WalletNetwork: Decodable, FetchableRecord, Sendable {
    
    enum CodingKeys: String, CodingKey {
        case name
        case chainID = "chain_id"
        case iconURL = "icon_url"
        case path
        case destination
    }
    
    let name: String
    let chainID: String
    let iconURL: String
    let path: String
    let compactAddress: String
    
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let destination = try container.decode(String.self, forKey: .destination)
        name = try container.decode(String.self, forKey: .name)
        chainID = try container.decode(String.self, forKey: .chainID)
        iconURL = try container.decode(String.self, forKey: .iconURL)
        path = try container.decode(String.self, forKey: .path)
        compactAddress = Address.compactRepresentation(of: destination)
    }
    
}
