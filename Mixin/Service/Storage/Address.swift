import Foundation
import GRDB
import MixinClient

class Address: @unchecked Sendable, Codable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey, CaseIterable {
        case type
        case addressId = "address_id"
        case chainId = "chain_id"
        case assetId = "asset_id"
        case destination
        case label
        case tag
        case fee
        case dust
        case updatedAt = "updated_at"
        case lastUsedAt = "last_used_at"
    }
    
    let type: String
    let addressId: String
    let chainId: String
    let assetId: String
    let destination: String
    let label: String
    let tag: String
    let fee: String
    let dust: String
    let updatedAt: String
    let lastUsedAt: String? // Local only
    
    var decimalDust: Decimal { Decimal(string: dust, locale: .enUSPOSIX) ?? 0 }
    
    required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        addressId = try container.decode(String.self, forKey: .addressId)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        chainId = try container.decodeIfPresent(String.self, forKey: .chainId) ?? ""
        assetId = try container.decodeIfPresent(String.self, forKey: .assetId) ?? ""
        destination = try container.decodeIfPresent(String.self, forKey: .destination) ?? ""
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        tag = try container.decodeIfPresent(String.self, forKey: .tag) ?? ""
        fee = try container.decodeIfPresent(String.self, forKey: .fee) ?? ""
        dust = try container.decodeIfPresent(String.self, forKey: .dust) ?? ""
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        lastUsedAt = try container.decodeIfPresent(String.self, forKey: .lastUsedAt)
    }
    
}

extension Address: TableRecord, PersistableRecord {
    
    static let databaseTableName = "addresses"
    static let persistenceConflictPolicy = PersistenceConflictPolicy(insert: .replace, update: .replace)
    
}

extension Address {
    
    struct MatchKey: Hashable {
        
        let chainID: String
        let destination: String
        let tag: String
        
        init(_ address: Address) {
            self.init(chainID: address.chainId, destination: address.destination, tag: address.tag)
        }
        
        init(chainID: String, destination: String, tag: String) {
            self.chainID = chainID
            self.destination = ChainID.evmChainIDs.contains(chainID) ? destination.lowercased() : destination
            self.tag = tag
        }
        
        static func matching(
            chainID: String,
            receiver: String,
            in keys: Set<Self>,
        ) -> Self? {
            // A colon can belong to the destination or tag. Prefer an exact address match.
            let key = Self(chainID: chainID, destination: receiver, tag: "")
            if keys.contains(key) {
                return key
            }
            for separator in receiver.indices where receiver[separator] == ":" {
                let candidate = Self(
                    chainID: chainID,
                    destination: String(receiver[..<separator]),
                    tag: String(receiver[receiver.index(after: separator)...]),
                )
                if !candidate.tag.isEmpty && keys.contains(candidate) {
                    return candidate
                }
            }
            return nil
        }
        
    }
    
    static func fullRepresentation(destination: String, tag: String) -> String {
        tag.isEmpty ? destination : "\(destination):\(tag)"
    }
    
    static func compactRepresentation(of string: String) -> String {
        TextTruncation.truncateMiddle(string: string, prefixCount: 8, suffixCount: 6)
    }
    
}

extension Address {
    
    func matches(lowercasedKeyword keyword: String) -> Bool {
        label.lowercased().contains(keyword)
        || destination.lowercased().contains(keyword)
        || tag.lowercased().contains(keyword)
    }
    
}
