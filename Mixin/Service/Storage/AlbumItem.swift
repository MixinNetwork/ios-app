import Foundation
import MixinStorage

struct AlbumItem {
    
    let album: StickerAlbum
    let stickers: [StickerItem]
    var isAdded: Bool
    
    init(album: StickerAlbum, stickers: [StickerItem]) {
        self.album = album
        self.stickers = stickers
        self.isAdded = album.isAdded
    }
    
}
