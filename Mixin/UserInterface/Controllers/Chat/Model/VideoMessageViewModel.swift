import MixinFoundation
import UIKit
import MessagingEngine
import MixinClient

class VideoMessageViewModel: PhotoRepresentableMessageViewModel, AttachmentLoadingViewModel {
    
    static let byteCountFormatter = ByteCountFormatter()
    
    private(set) var duration: String?
    private(set) var fileSize: String?
    private(set) var durationLabelOrigin = CGPoint.zero
    
    var transcriptId: String? {
        didSet {
            loadBetterThumbnailIfNeeded()
        }
    }
    var progress: Double?
    
    var showPlayIconOnMediaStatusDone: Bool {
        return true
    }
    
    var mediaStatus: String? {
        get {
            return message.mediaStatus
        }
        set {
            message.mediaStatus = newValue
            if newValue != MediaStatus.pending.rawValue {
                progress = nil
            }
            updateOperationButtonStyle()
            (duration, fileSize) = VideoMessageViewModel.durationAndFileSizeRepresentation(ofMessage: message)
        }
    }
    
    private var isBetterThumbnailLoaded = false
    
    override init(message: MessageItem, fonts: MessageFontSet.Snapshot) {
        super.init(message: message, fonts: fonts)
        update(mediaUrl: message.mediaUrl, mediaSize: message.mediaSize, mediaDuration: message.mediaDuration)
        updateOperationButtonStyle()
    }
    
    override func layout(width: CGFloat, style: MessageViewModel.Style) {
        super.layout(width: width, style: style)
        loadBetterThumbnailIfNeeded()
        if style.contains(.received) {
            durationLabelOrigin = CGPoint(x: photoFrame.origin.x + 16,
                                          y: photoFrame.origin.y + 8)
            if quotedMessageViewModel != nil {
                durationLabelOrigin.x -= 9
            }
        } else {
            durationLabelOrigin = CGPoint(x: photoFrame.origin.x + 10,
                                          y: photoFrame.origin.y + 8)
            if quotedMessageViewModel != nil {
                durationLabelOrigin.x -= 2
            }
        }
    }
    
    override func update(mediaUrl: String?, mediaSize: Int64?, mediaDuration: Int64?) {
        super.update(mediaUrl: mediaUrl, mediaSize: mediaSize, mediaDuration: mediaDuration)
        (duration, fileSize) = VideoMessageViewModel.durationAndFileSizeRepresentation(ofMessage: message)
        loadBetterThumbnailIfNeeded()
    }
    
    
    private static func durationAndFileSizeRepresentation(ofMessage message: MessageItem) -> (String?, String?) {
        var durationRepresentation: String?
        if let mediaDuration = message.mediaDuration {
            let duration = ceil(Double(mediaDuration) / millisecondsPerSecond)
            durationRepresentation = mediaDurationFormatter.string(from: duration)
        }
        
        var fileSize: String?
        if let mediaSize = message.mediaSize {
            fileSize = VideoMessageViewModel.byteCountFormatter.string(fromByteCount: mediaSize)
        }
        
        return (durationRepresentation, fileSize)
    }
    
    private func loadBetterThumbnailIfNeeded() {
        guard !isBetterThumbnailLoaded, let videoFilename = message.mediaUrl else {
            return
        }
        guard let attachments = client?.attachments else {
            return
        }
        let cover: URL?
        let videoURL: URL?
        if let transcriptId {
            cover = attachments.transcriptVideoThumbnailURL(transcriptID: transcriptId, videoFilename: videoFilename)
            videoURL = attachments.transcriptFileURL(transcriptID: transcriptId, filename: videoFilename)
        } else {
            cover = attachments.videoThumbnailURL(videoFilename: videoFilename)
            videoURL = attachments.fileURL(for: .videos, filename: videoFilename)
        }
        guard let betterThumbnailURL = cover else {
            return
        }
        if let betterThumbnail = UIImage(contentsOfFile: betterThumbnailURL.path) {
            thumbnail = betterThumbnail
            isBetterThumbnailLoaded = true
        } else {
            if let videoURL, let thumbnailImage = UIImage(withFirstFrameOfVideoAtURL: videoURL) {
                thumbnailImage.saveToFile(path: betterThumbnailURL)
                thumbnail = thumbnailImage
                isBetterThumbnailLoaded = true
            }
        }
    }
    
}
