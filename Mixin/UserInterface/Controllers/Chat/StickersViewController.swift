import MixinStorage
import UIKit

class StickersViewController: StickersCollectionViewController, ConversationInputAccessible {
    
    static let stickerUsedAtDidUpdateNotification = NSNotification.Name("one.mixin.messenger.StickersViewController.stickerUsedAtDidUpdate")
    static let stickerUserInfoKey = "sticker"
    
    var stickers = [StickerItem]()
    
    override var isEmpty: Bool {
        return stickers.isEmpty
    }
    
    func load(stickers: [StickerItem]) {
        self.stickers = stickers
        collectionView.reloadData()
        collectionView.setContentOffset(.zero, animated: false)
    }
    
    func send(sticker: StickerItem) {
        composer?.sendMessage(
            type: .signalSticker,
            quote: nil,
            value: sticker,
            silentNotification: false,
        )
        guard let client = composer?.client else {
            return
        }
        client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [self] in
            let newUsedAt = Date().rfc3339String()
            try await client.stickers.markUsed(id: sticker.stickerID, at: newUsedAt)
            var newSticker = sticker
            newSticker.lastUseAt = newUsedAt
            NotificationCenter.default.post(name: Self.stickerUsedAtDidUpdateNotification,
                                            object: self,
                                            userInfo: [Self.stickerUserInfoKey: newSticker])
        }
    }
    
    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return stickers.count
    }
    
    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: cellReuseId, for: indexPath) as! StickerPreviewCell
        let sticker = stickers[indexPath.row]
        cell.stickerView.load(sticker: sticker)
        return cell
    }
    
    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        send(sticker: stickers[indexPath.row])
    }
    
}
