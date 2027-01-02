import Foundation
import GRDB

public struct Sticker: Sendable, Equatable, Codable, FetchableRecord, PersistableRecord {
    
    public static let databaseTableName = "stickers"
    
    public let stickerID: String
    public let name: String
    public let assetURL: String
    public let assetType: String
    public let assetWidth: Int
    public let assetHeight: Int
    public var lastUseAt: String?
    public let albumID: String?
    
    public init(
        stickerID: String,
        name: String,
        assetURL: String,
        assetType: String,
        assetWidth: Int,
        assetHeight: Int,
        lastUseAt: String?,
        albumID: String?,
    ) {
        self.stickerID = stickerID
        self.name = name
        self.assetURL = assetURL
        self.assetType = assetType
        self.assetWidth = assetWidth
        self.assetHeight = assetHeight
        self.lastUseAt = lastUseAt
        self.albumID = albumID
    }
    
    public enum CodingKeys: String, CodingKey {
        case stickerID = "sticker_id"
        case name
        case assetURL = "asset_url"
        case assetType = "asset_type"
        case assetWidth = "asset_width"
        case assetHeight = "asset_height"
        case lastUseAt = "last_used_at"
        case albumID = "album_id"
    }
    
}
