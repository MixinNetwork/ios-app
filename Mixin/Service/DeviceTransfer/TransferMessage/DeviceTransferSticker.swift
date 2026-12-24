import Foundation
import MixinClient

struct DeviceTransferSticker {
    
    let stickerId: String
    let name: String
    let assetUrl: String
    let assetType: String
    let assetWidth: Int
    let assetHeight: Int
    let lastUseAt: String?
    let albumId: String?
    let createdAt: String
    
    init(sticker: Sticker) {
        stickerId = sticker.stickerID
        name = sticker.name
        assetUrl = sticker.assetURL
        assetType = sticker.assetType
        assetWidth = sticker.assetWidth
        assetHeight = sticker.assetHeight
        lastUseAt = sticker.lastUseAt
        albumId = sticker.albumID
        createdAt = "2017-10-25T00:00:00.000Z"
    }
    
    func toSticker() -> Sticker {
        Sticker(
            stickerID: stickerId,
            name: name,
            assetURL: assetUrl,
            assetType: assetType,
            assetWidth: assetWidth,
            assetHeight: assetHeight,
            lastUseAt: lastUseAt,
            albumID: albumId,
        )
    }
    
}

extension DeviceTransferSticker: DeviceTransferRecord {
    
    enum CodingKeys: String, CodingKey {
        case stickerId = "sticker_id"
        case name
        case assetUrl = "asset_url"
        case assetType = "asset_type"
        case assetWidth = "asset_width"
        case assetHeight = "asset_height"
        case lastUseAt = "last_used_at"
        case albumId = "album_id"
        case createdAt = "created_at"
    }
    
}
