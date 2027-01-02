import Foundation
import GRDB

public struct StickerItem: Sendable {
    
    public let stickerID: String
    public let name: String
    public let assetURL: String
    public let assetType: String
    public let assetWidth: Int
    public let assetHeight: Int
    public var lastUseAt: String?
    public let category: String?
    public let isAdded: Bool
    public let albumID: String?
    

}

extension StickerItem: Codable, FetchableRecord {
    
    public enum CodingKeys: String, CodingKey {
        case stickerID = "sticker_id"
        case name
        case assetURL = "asset_url"
        case assetType = "asset_type"
        case assetWidth = "asset_width"
        case assetHeight = "asset_height"
        case lastUseAt = "last_used_at"
        case category
        case isAdded = "added"
        case albumID = "album_id"
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stickerID = try container.decode(String.self, forKey: .stickerID)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        assetURL = try container.decodeIfPresent(String.self, forKey: .assetURL) ?? ""
        assetType = try container.decodeIfPresent(String.self, forKey: .assetType) ?? ""
        assetWidth = try container.decodeIfPresent(Int.self, forKey: .assetWidth) ?? 0
        assetHeight = try container.decodeIfPresent(Int.self, forKey: .assetHeight) ?? 0
        lastUseAt = try container.decodeIfPresent(String.self, forKey: .lastUseAt)
        category = try container.decodeIfPresent(String.self, forKey: .category)
        isAdded = try container.decode(Bool.self, forKey: .isAdded)
        albumID = try container.decodeIfPresent(String.self, forKey: .albumID)
    }
    
}

extension StickerItem {
    
    public var assetTypeIsJSON: Bool {
        assetType.uppercased() == "JSON"
    }
    
}
