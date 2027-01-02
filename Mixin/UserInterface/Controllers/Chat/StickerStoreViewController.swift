import UIKit

final class StickerStoreViewController: UIViewController {
    
    private let stickerStore: StickerStore
    
    private weak var flowLayout: UICollectionViewFlowLayout!
    private weak var collectionView: UICollectionView!
    
    private let maxBannerCount = 3
    
    private var bannerItems = [AlbumItem]()
    private var listItems = [AlbumItem]()
    
    init(stickerStore: StickerStore) {
        self.stickerStore = stickerStore
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("Storyboard not supported")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    override func loadView() {
        let flowLayout = UICollectionViewFlowLayout()
        flowLayout.minimumLineSpacing = 13
        flowLayout.minimumInteritemSpacing = 10
        let collectionView = UICollectionView(
            frame: .zero,
            collectionViewLayout: flowLayout,
        )
        collectionView.backgroundColor = R.color.background()
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.dataSource = self
        collectionView.delegate = self
        view = collectionView
        self.collectionView = collectionView
        self.flowLayout = flowLayout
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.register(R.nib.stickerStorePreviewCell)
        collectionView.register(
            R.nib.stickerStoreBannerView,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
        )
        navigationItem.title = R.string.localizable.sticker_store()
        navigationItem.leftBarButtonItem = .tintedIcon(
            image: R.image.ic_title_close(),
            target: self,
            action: #selector(dismissAction(_:)),
        )
        navigationItem.rightBarButtonItem = .tintedIcon(
            image: R.image.ic_sticker_setting(),
            target: self,
            action: #selector(editAction(_:)),
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(updateAlbumAddStatus(_:)),
            name: StickerStore.addedAlbumsDidChangeNotification,
            object: stickerStore
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadData),
            name: StickerStore.didRefreshNotification,
            object: stickerStore
        )
        reloadData()
        stickerStore.refresh()
    }
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        flowLayout.itemSize = CGSize(width: view.bounds.width, height: 104)
        if bannerItems.isEmpty {
            flowLayout.headerReferenceSize = .zero
        } else {
            let size = ScreenWidth.current <= .short
                ? CGSize(width: view.bounds.width, height: 208)
                : CGSize(width: view.bounds.width, height: 238)
            flowLayout.headerReferenceSize = size
        }
    }
    
    @objc private func dismissAction(_ sender: Any) {
        dismiss(animated: true, completion: nil)
    }
    
    @objc private func editAction(_ sender: Any) {
        let viewController = StickersEditingViewController(stickerStore: stickerStore)
        navigationController?.pushViewController(viewController, animated: true)
    }
    
}

extension StickerStoreViewController: UICollectionViewDataSource {
    
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return listItems.count
    }
    
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: R.reuseIdentifier.sticker_store_preview, for: indexPath)!
        if indexPath.item < listItems.count {
            let item = listItems[indexPath.item]
            cell.albumItem = item
            cell.onToggle = {
                if item.isAdded {
                    self.stickerStore.setAdded(false, item: item)
                } else {
                    self.stickerStore.setAdded(true, item: item)
                }
            }
        }
        return cell
    }
    
    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: R.reuseIdentifier.sticker_banner, for: indexPath)!
        header.albumItems = bannerItems
        header.onSelected = { [weak self] item in
            self?.showStickerAlbumPreviewController(with: item)
        }
        return header
    }
    
}

extension StickerStoreViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < listItems.count else {
            return
        }
        showStickerAlbumPreviewController(with: listItems[indexPath.row])
    }
    
}

extension StickerStoreViewController {
    
    @objc private func reloadData() {
        if stickerStore.client.userDefaults.user[.hasNewStickers] {
                stickerStore.client.userDefaults.user[.hasNewStickers] = false
                NotificationCenter.default.post(name: StickerStore.badgeChanged, object: stickerStore)
        }
        let maxBannerCount = maxBannerCount
        stickerStore.client.runTaskIgnoringLifecycleInterruption(category: "Chat") { [weak self, stickerStore] in
            var bannerItems = [AlbumItem]()
            var listItems = [AlbumItem]()
            let albums = try await stickerStore.loadAlbums(for: .store)
            for item in albums {
                if !item.album.banner.isNilOrEmpty, bannerItems.count < maxBannerCount {
                    bannerItems.append(item)
                } else {
                    listItems.append(item)
                }
            }
            DispatchQueue.main.async {
                guard let self = self else {
                    return
                }
                self.bannerItems = bannerItems
                self.listItems = listItems
                self.collectionView.reloadData()
            }
        }
    }
    
    @objc private func updateAlbumAddStatus(_ notification: Notification) {
        guard
            let albumId = notification.userInfo?["albumID"] as? String,
            let isAdded = notification.userInfo?["added"] as? Bool
        else {
            return
        }
        if let index = bannerItems.firstIndex(where: { $0.album.albumID == albumId }) {
            bannerItems[index].isAdded = isAdded
        } else if let index = listItems.firstIndex(where: { $0.album.albumID == albumId }) {
            listItems[index].isAdded = isAdded
        }
        collectionView.reloadData()
    }
    
    private func showStickerAlbumPreviewController(with item: AlbumItem) {
        let viewController = StickersAlbumPreviewViewController.instance(stickerStore: stickerStore, with: item)
        viewController.presentAsChild(of: self)
    }
    
}
