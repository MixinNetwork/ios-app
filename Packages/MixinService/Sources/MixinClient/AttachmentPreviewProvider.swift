import Foundation
import MixinStorage

/// Optional notification-only work. A preview must not change message status or own the original file.
public protocol AttachmentPreviewProvider: Sendable {
    func preview(
        for message: Message,
        policy: AttachmentPreviewPolicy,
        deadline: ContinuousClock.Instant,
    ) async throws -> AttachmentPreview?
}

public enum AttachmentPreview: Sendable, Equatable {
    case image(URL)
    case videoPoster(URL)
    case video(URL)
}

public struct AttachmentPreviewPolicy: Sendable {
    
    public let allowsNetworkAccess: Bool
    public let maximumDownloadBytes: Int64
    public let maximumPixelSize: Int
    
    public init(allowsNetworkAccess: Bool, maximumDownloadBytes: Int64, maximumPixelSize: Int) {
        self.allowsNetworkAccess = allowsNetworkAccess
        self.maximumDownloadBytes = maximumDownloadBytes
        self.maximumPixelSize = maximumPixelSize
    }
    
}
