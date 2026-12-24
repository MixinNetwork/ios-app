import UIKit

class FavoriteStickersViewController: StickersViewController {
    
    private let stickerStore: StickerStore
    
    init(stickerStore: StickerStore, index: Int) {
        self.stickerStore = stickerStore
        super.init(nibName: nil, bundle: nil)
        self.index = index
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(favoriteStickerDidChange(_:)),
                                               name: StickerStore.favoriteStickersDidChangeNotification,
                                               object: stickerStore)
    }
    
    required init?(coder aDecoder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    @objc func favoriteStickerDidChange(_ notification: Notification) {
        Task { [stickerStore] in
            guard let stickers = try? await stickerStore.client.stickers.favorites() else {
                return
            }
            DispatchQueue.main.async {
                self.stickers = stickers
                self.collectionView.reloadData()
            }
        }
    }
    
    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return stickers.count + 1
    }
    
    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: cellReuseId, for: indexPath) as! StickerPreviewCell
        if indexPath.row == 0 {
            cell.stickerView.load(image: R.image.ic_sticker_add(), contentMode: .center)
        } else {
            let sticker = stickers[indexPath.row - 1]
            cell.stickerView.load(sticker: sticker)
        }
        return cell
    }
    
    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if indexPath.row == 0 {
            let vc = StickerManagerViewController.instance(stickerStore: stickerStore)
            navigationController?.pushViewController(vc, animated: true)
        } else {
            send(sticker: stickers[indexPath.row - 1])
        }
    }
    
}
