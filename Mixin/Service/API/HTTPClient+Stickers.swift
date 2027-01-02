import Foundation
import MixinClient

extension HTTPClient {
    
    enum FavoriteSticker: Sendable {
        case existing(String)
        case image(String)
    }
    
    func stickerAlbums() async throws(HTTPClientError) -> [StickerAlbum] {
        try await request(method: .get, path: "/stickers/albums")
    }
    
    func stickerAlbum(id: String) async throws(HTTPClientError) -> StickerAlbum {
        try await request(method: .get, path: "/albums/\(id)")
    }
    
    func albumStickers(id: String) async throws(HTTPClientError) -> [StickerResponse] {
        try await request(method: .get, path: "/stickers/albums/\(id)")
    }
    
    func addSticker(_ sticker: FavoriteSticker) async throws(HTTPClientError) -> StickerResponse {
        let body = switch sticker {
        case let .existing(id):
            ["sticker_id": id]
        case let .image(data):
            ["data_base64": data]
        }
        return try await request(method: .post, path: "/stickers/favorite/add", body: body)
    }
    
    func removeStickers(ids: [String]) async throws(HTTPClientError) {
        let _: EmptyResponse = try await request(method: .post, path: "/stickers/favorite/remove", body: ids)
    }
    
}

extension StickerResponse {
    
    func sticker() -> Sticker {
        Sticker(
            stickerID: stickerID,
            name: name,
            assetURL: assetURL,
            assetType: assetType,
            assetWidth: assetWidth,
            assetHeight: assetHeight,
            lastUseAt: nil,
            albumID: albumID,
        )
    }
    
}
