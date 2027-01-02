import MixinClient
import Foundation
import SDWebImage

extension SDWebImageManager {
    
    static let localImage = SDWebImageManager(cache: SDImageCache.shared, loader: LocalImageLoader())
    static let assetIcon = SDWebImageManager(cache: SDImageCache.assetIcon, loader: SDImageLoadersManager.shared)
    
}

extension SDImageCacheConfig {
    
    static let persistent: SDImageCacheConfig = {
        let config = SDImageCacheConfig()
        config.maxDiskAge = -1
        return config
    }()
    
}

extension SDImageCache {
    
    
    internal static let assetIcon = SDImageCache(namespace: "AssetIcon", diskCacheDirectory: documentPath, config: .persistent)
    
    private static let documentPath = (try? AppGroupContainer.resolve(groupIdentifier: MixinClientConfiguration.appGroupIdentifier))?.documentsURL.path
    
}

let localImageContext: [SDWebImageContextOption: Any] = [
    .customManager: SDWebImageManager.localImage,
    .storeCacheType: SDImageCacheType.memory.rawValue,
    .originalStoreCacheType: SDImageCacheType.memory.rawValue,
    .imageThumbnailPixelSize: CGSize(width: 8192, height: 8192),
]

let assetIconContext: [SDWebImageContextOption: Any] = [
    .customManager: SDWebImageManager.assetIcon
]
