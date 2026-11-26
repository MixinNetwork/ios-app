import Foundation
import GRDB

public class Address: Codable, DatabaseColumnConvertible, MixinFetchableRecord, MixinEncodableRecord {
    
    public enum CodingKeys: String, CodingKey, CaseIterable {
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
    
    public let type: String
    public let addressId: String
    public let chainId: String
    public let assetId: String
    public let destination: String
    public let label: String
    public let tag: String
    public let fee: String
    public let dust: String
    public let updatedAt: String
    public let lastUsedAt: String? // Local only
    
    public private(set) lazy var decimalDust = Decimal(string: dust, locale: .enUSPOSIX) ?? 0
    
    required public init(from decoder: Decoder) throws {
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
    
    public static let databaseTableName = "addresses"
    
}

extension Address {
    
    public static func fullRepresentation(destination: String, tag: String) -> String {
        tag.isEmpty ? destination : "\(destination):\(tag)"
    }
    
    public static func compactRepresentation(of string: String) -> String {
        TextTruncation.truncateMiddle(string: string, prefixCount: 8, suffixCount: 6)
    }
    
}

extension Address {
    
    public func matches(lowercasedKeyword keyword: String) -> Bool {
        label.lowercased().contains(keyword)
        || destination.lowercased().contains(keyword)
        || tag.lowercased().contains(keyword)
    }
    
}
