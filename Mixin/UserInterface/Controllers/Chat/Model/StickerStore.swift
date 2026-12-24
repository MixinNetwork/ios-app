import UIKit
import MixinClient
@preconcurrency import SDWebImage

@MainActor
final class StickerStore {
    
    enum AlbumList: Sendable {
        case added
        case store
        
        func select(from albums: [StickerAlbum]) -> [StickerAlbum] {
            switch self {
            case .added:
                return albums
                    .filter { $0.isAdded && $0.category != "PERSONAL" }
                    .sorted { $0.orderedAt > $1.orderedAt }
            case .store:
                return albums
                    .filter { $0.category == "SYSTEM" && $0.isVerified }
                    .sorted { $0.updatedAt > $1.updatedAt }
            }
        }
        
        func items(for albums: [StickerAlbum], stickers: [String: [StickerItem]]) -> [AlbumItem] {
            albums.compactMap { album in
                if self == .store && stickers[album.albumID] == nil {
                    return nil
                }
                return AlbumItem(album: album, stickers: stickers[album.albumID] ?? [])
            }
        }
    }
    
    static let addedAlbumsDidChangeNotification = Notification.Name("one.mixin.chat.addedAlbums")
    static let albumsOrderDidChangeNotification = Notification.Name("one.mixin.chat.albumOrder")
    static let favoriteStickersDidChangeNotification = Notification.Name("one.mixin.chat.favorites")
    static let didRefreshNotification = Notification.Name("one.mixin.chat.stickers")
    static let badgeChanged = Notification.Name("one.mixin.chat.stickerBadge")
    
    static let cache: SDImageCache = {
        let config = SDImageCacheConfig()
        config.maxDiskAge = -1
        let container = try? AppGroupContainer.resolve(groupIdentifier: MixinClientConfiguration.appGroupIdentifier)
        return SDImageCache(namespace: "Sticker", diskCacheDirectory: container?.documentsURL.path, config: config)
    }()
    static let manager = SDWebImageManager(cache: cache, loader: SDImageLoadersManager.shared)
    
    private static let persistentPrefetcher: SDWebImagePrefetcher = {
        let prefetcher = SDWebImagePrefetcher(imageManager: manager)
        prefetcher.context = [.animatedImageClass: SDAnimatedImage.self]
        return prefetcher
    }()
    private static let purgablePrefetcher: SDWebImagePrefetcher = {
        let prefetcher = SDWebImagePrefetcher(imageManager: .shared)
        prefetcher.context = [.animatedImageClass: SDAnimatedImage.self]
        return prefetcher
    }()
    
    let client: MixinClient
    
    private let cacheQueue = DispatchQueue(label: "one.mixin.chat.stickers")
    private var refreshTask: Task<Void, Never>?
    private var lastChange: Task<Void, Never>?
    private var prefetchers: [String: (id: UUID, token: SDWebImagePrefetchToken)] = [:]
    
    nonisolated init(client: MixinClient) {
        self.client = client
    }
    
    func refreshStickersIfNeeded() {
        if let date = client.userDefaults.user[.stickerRefreshDate], -date.timeIntervalSinceNow < 86400 {
            return
        }
        refresh()
    }
    
    func refresh() {
        guard refreshTask == nil else {
            return
        }
        refreshTask = Task {
            defer {
                refreshTask = nil
            }
            do {
                let albums = try await client.http.stickerAlbums()
                let local = try await client.stickers.albums()
                let dates = Dictionary(uniqueKeysWithValues: local.map { ($0.albumID, $0.updatedAt) })
                let initial = client.userDefaults.user[.stickerRefreshDate] == nil
                var changed = albums.filter {
                    dates[$0.albumID] != $0.updatedAt || (initial && $0.banner?.isEmpty == false)
                }
                if initial {
                    changed.sort { $0.updatedAt < $1.updatedAt }
                }
                var order = 0
                for var album in changed {
                    if initial && album.automaticallyDownloads {
                        album.isAdded = true
                        if album.banner?.isEmpty == false {
                            order += 1
                            album.orderedAt = order
                        }
                    }
                    do {
                        let item = try await sync(album: album)
                        prefetch(item)
                    } catch {
                        if MixinClientError.isLifecycleInterruption(error) {
                            return
                        }
                        client.logs.general.error(category: "StickerAlbum", message: "\(error)")
                    }
                }
                client.userDefaults.user[.stickerRefreshDate] = Date()
                if !changed.isEmpty {
                    client.userDefaults.user[.hasNewStickers] = true
                    for name in [Self.badgeChanged, Self.favoriteStickersDidChangeNotification, Self.didRefreshNotification] {
                        NotificationCenter.default.post(name: name, object: self)
                    }
                }
            } catch {
                if !MixinClientError.isLifecycleInterruption(error) {
                    client.logs.general.error(category: "Stickers", message: "\(error)")
                }
            }
        }
    }
    
    func sync(album: StickerAlbum) async throws -> AlbumItem {
        let rows = try await client.http.albumStickers(id: album.albumID)
        try Task.checkCancellation()
        let savedAlbum = try await client.stickers.save(
            album: album,
            stickers: rows.map { ($0.sticker(), $0.createdAt) },
        )
        let items = try await client.stickers.items(albumIDs: [savedAlbum.albumID])
        return AlbumItem(album: savedAlbum, stickers: items[savedAlbum.albumID] ?? [])
    }
    
    func loadAlbums(for list: AlbumList) async throws -> [AlbumItem] {
        let albums = try await client.stickers.albums()
        let selected = list.select(from: albums)
        let stickers = try await client.stickers.items(albumIDs: selected.map(\.albumID))
        return list.items(for: selected, stickers: stickers)
    }
    
    func updateAlbumsOrder(albumIDs: [String]) {
        lastChange = Task { [lastChange] in
            await lastChange?.value
            do {
                try await client.stickers.reorder(albumIDs: albumIDs)
                NotificationCenter.default.post(name: Self.albumsOrderDidChangeNotification, object: self)
            } catch {
                client.logs.general.error(category: "Stickers", message: "\(error)")
            }
        }
    }
    
    func setAdded(_ added: Bool, item: AlbumItem) {
        lastChange = Task { [lastChange] in
            await lastChange?.value
            do {
                let id = item.album.albumID
                try await client.stickers.setAdded(added, albumID: id)
                if added {
                    NotificationCenter.default.post(
                        name: Self.addedAlbumsDidChangeNotification,
                        object: self,
                        userInfo: ["albumID": id, "added": true],
                    )
                    let keys = item.stickers.map(\.assetURL) + [item.album.banner].compactMap { $0 }
                    let source = SDImageCache.shared
                    let target = Self.cache
                    // Finish within `lastChange`, so a subsequent removal always sees the prefetch to cancel
                    let missingURLs = await withCheckedContinuation { continuation in
                        cacheQueue.async {
                            var missingURLs: [URL] = []
                            for key in keys {
                                if target.diskImageDataExists(withKey: key) {
                                    source.removeImageFromDisk(forKey: key)
                                } else if let data = source.diskImageData(forKey: key) {
                                    target.storeImageData(toDisk: data, forKey: key)
                                    source.removeImageFromDisk(forKey: key)
                                } else if let url = URL(string: key) {
                                    missingURLs.append(url)
                                }
                            }
                            continuation.resume(returning: missingURLs)
                        }
                    }
                    prefetchPersistently(urls: missingURLs, albumID: id)
                } else {
                    let favorites = try await client.stickers.favorites()
                    NotificationCenter.default.post(
                        name: Self.addedAlbumsDidChangeNotification,
                        object: self,
                        userInfo: ["albumID": id, "added": false],
                    )
                    prefetchers.removeValue(forKey: id)?.token.cancel()
                    let excluded = Set(favorites.map(\.stickerID))
                    let keys = item.stickers.filter { !excluded.contains($0.stickerID) }.map(\.assetURL)
                        + [item.album.banner].compactMap { $0 }
                    let source = Self.cache
                    let target = SDImageCache.shared
                    cacheQueue.async {
                        for key in keys {
                            if !target.diskImageDataExists(withKey: key), let data = source.diskImageData(forKey: key) {
                                target.storeImageData(toDisk: data, forKey: key)
                            }
                            source.removeImageFromDisk(forKey: key)
                        }
                    }
                }
            } catch {
                client.logs.general.error(category: "Stickers", message: "\(error)")
            }
        }
    }
    
    func addFavorite(_ favorite: HTTPClient.FavoriteSticker) async throws -> StickerResponse {
        let response = try await client.http.addSticker(favorite)
        do {
            try await saveFavorite(response)
        } catch {
            // Already added on the server, do not report local failures as failed to add
            if !MixinClientError.isLifecycleInterruption(error) {
                client.logs.general.error(category: "Stickers", message: "\(error)")
                refresh()
            }
        }
        return response
    }
    
    private func saveFavorite(_ response: StickerResponse) async throws {
        let local = try await client.stickers.albums().first { $0.category == "PERSONAL" }
        let album: StickerAlbum
        if let local {
            album = local
        } else if let id = response.albumID {
            album = try await client.http.stickerAlbum(id: id)
        } else {
            refresh()
            return
        }
        try Task.checkCancellation()
        try await client.stickers.save(album: album, stickers: [(response.sticker(), response.createdAt)])
        NotificationCenter.default.post(name: Self.favoriteStickersDidChangeNotification, object: self)
    }
    
    func addFavorite(id: String) {
        Task {
            do {
                _ = try await addFavorite(.existing(id))
                showAutoHiddenHud(style: .notification, text: R.string.localizable.added())
            } catch {
                showAutoHiddenHud(style: .error, text: error.localizedDescription)
            }
        }
    }
    
    private func prefetch(_ item: AlbumItem) {
        var persistentURLs = [item.album.iconURL]
        var purgableURLs: [String] = []
        if item.album.automaticallyDownloads || item.isAdded {
            for sticker in item.stickers {
                if sticker.isAdded {
                    persistentURLs.append(sticker.assetURL)
                } else {
                    purgableURLs.append(sticker.assetURL)
                }
            }
        }
        if let banner = item.album.banner {
            if item.isAdded {
                persistentURLs.append(banner)
            } else {
                purgableURLs.append(banner)
            }
        }
        prefetchPersistently(urls: persistentURLs.compactMap(URL.init(string:)), albumID: item.album.albumID)
        let purgable = purgableURLs.compactMap(URL.init(string:))
        if !purgable.isEmpty {
            Self.purgablePrefetcher.prefetchURLs(purgable)
        }
    }
    
    private func prefetchPersistently(urls: [URL], albumID: String) {
        guard !urls.isEmpty else {
            return
        }
        prefetchers.removeValue(forKey: albumID)?.token.cancel()
        let requestID = UUID()
        let token = Self.persistentPrefetcher.prefetchURLs(
            urls,
            progress: nil,
        ) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.prefetchers[albumID]?.id == requestID else {
                    return
                }
                self.prefetchers.removeValue(forKey: albumID)
            }
        }
        if let token {
            prefetchers[albumID] = (requestID, token)
        }
    }
    
}
