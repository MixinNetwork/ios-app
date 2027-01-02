import Foundation
import GRDB
import MixinClient

struct TokenExtra: Sendable {
    
    let assetID: String
    let kernelAssetID: String
    let isHidden: Bool
    let balance: String?
    let updatedAt: String
    
    init(
        assetID: String, kernelAssetID: String,
        isHidden: Bool, balance: String?, updatedAt: String
    ) {
        self.assetID = assetID
        self.kernelAssetID = kernelAssetID
        self.isHidden = isHidden
        self.balance = balance
        self.updatedAt = updatedAt
    }
    
}

extension TokenExtra: Codable, DatabaseColumnConvertible, FetchableRecord {
    
    enum CodingKeys: String, CodingKey {
        case assetID = "asset_id"
        case kernelAssetID = "kernel_asset_id"
        case isHidden = "hidden"
        case balance
        case updatedAt = "updated_at"
    }
    
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.assetID = try container.decode(String.self, forKey: .assetID)
        self.kernelAssetID = try container.decode(String.self, forKey: .kernelAssetID)
        self.isHidden = try container.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        self.balance = try container.decodeIfPresent(String.self, forKey: .balance)
        self.updatedAt = try container.decode(String.self, forKey: .updatedAt)
    }
    
}

extension TokenExtra: TableRecord, PersistableRecord {
    
    static let databaseTableName = "tokens_extra"
    
}
