import UIKit
import NativeShell
import SDWebImage
import MixinServices

final class NshImage: NshComponent {

    private final class ImageView: UIImageView {
        var circular = false
        var fit: String?

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = circular ? min(bounds.width, bounds.height) / 2 : 0
            switch fit {
            case "fill": contentMode = .scaleToFill
            case "contain": contentMode = .scaleAspectFit
            case "none": contentMode = .center
            case "scale-down":
                let size = image?.size ?? .zero
                contentMode = size.width > bounds.width || size.height > bounds.height ? .scaleAspectFit : .center
            default: contentMode = .scaleAspectFill
            }
        }
    }

    private static let avatarPlaceholder = UIColor { traits in
        UIColor(rgbValue: traits.userInterfaceStyle == .dark ? 0x3B3F44 : 0xEFEFEF)
    }

    private let image = ImageView()
    private let context: NshComponentContext
    private var src: String?
    private var cacheKey: String?
    private var pending = false
    private var avatar = false
    private var tint: UIColor?
    var view: UIView { image }

    init(context: NshComponentContext) {
        self.context = context
        image.clipsToBounds = true
    }

    func setProp(_ name: String, _ value: Any?) {
        let string = value as? String
        switch name {
        case "src":
            guard src != string else { return }
            src = string
            scheduleLoad()
        case "cacheKey":
            guard cacheKey != string else { return }
            cacheKey = string
            scheduleLoad()
        case "placeholder":
            avatar = string == "avatar"
            updatePlaceholder()
        case "objectFit":
            image.fit = string
            image.setNeedsLayout()
        case "circular":
            image.circular = value as? Bool == true
            image.setNeedsLayout()
        case "tintColor":
            tint = string.flatMap { UIColor(hexString: $0) }
            image.tintColor = tint
            setImage(image.image)
        default:
            break
        }
    }

    private func updatePlaceholder() {
        image.backgroundColor = avatar && image.image == nil ? Self.avatarPlaceholder : .clear
    }

    private func setImage(_ result: UIImage?) {
        image.image = result?.withRenderingMode(tint == nil ? .alwaysOriginal : .alwaysTemplate)
        updatePlaceholder()
        image.setNeedsLayout()
    }

    private func scheduleLoad() {
        guard !pending else { return }
        pending = true
        image.sd_cancelCurrentImageLoad()
        setImage(nil)
        DispatchQueue.main.async { [weak self] in
            self?.load()
        }
    }

    private func load() {
        pending = false
        guard let src, let url = URL(string: src), url.scheme == "https", url.host != nil else { return }
        var options = assetIconContext
        if url.pathExtension.lowercased() == "svg" {
            // A vector image is drawn again by CoreSVG on the main thread whenever a recycled list
            // cell shows it, which stutters fast scrolling. Rasterize once at the view's pixel size.
            let side = max(image.bounds.width, image.bounds.height)
            let pixels = side > 0 ? ceil(side * image.traitCollection.displayScale) : 256
            options[.imageThumbnailPixelSize] = CGSize(width: pixels, height: pixels)
        }
        if let cacheKey, !cacheKey.isEmpty {
            options[.cacheKeyFilter] = SDWebImageCacheKeyFilter { _ in cacheKey }
        }
        image.sd_setImage(with: url, placeholderImage: nil, options: .avoidAutoSetImage, context: options,
                          progress: nil) { [weak self, cacheKey] result, _, _, _ in
            guard let self, !self.pending, self.src == src, self.cacheKey == cacheKey, let result else { return }
            self.setImage(result)
            self.context.emit("load", src)
        }
    }
}
