import Foundation
import MixinClient

protocol AttachmentLoadingViewModel: AnyObject {
    var transcriptId: String? { get set }
    var progress: Double? { get set }
    var showPlayIconOnMediaStatusDone: Bool { get }
    var operationButtonStyle: NetworkOperationButton.Style { get set }
    var mediaStatus: String? { get set }
    var sizeRepresentation: String { get }
    func cancelAttachmentLoading()
}

extension AttachmentLoadingViewModel where Self: MessageViewModel {
    
    var transferRequest: AttachmentTransferRequest? {
        guard let client else {
            return nil
        }
        return AttachmentTransferRequest(message: message, transcriptID: transcriptId, userID: client.userID)
    }
    
    func beginAttachmentLoading() {
        guard let client, let request = transferRequest,
              request.canStart(userInitiated: true, automaticDownloadAllowed: false) else {
            return
        }
        progress = 0
        mediaStatus = MediaStatus.pending.rawValue
        client.runTaskIgnoringLifecycleInterruption(category: "Chat") {
            try await client.attachmentTransfers.resume(request)
        }
    }
    
    func cancelAttachmentLoading() {
        guard let client, let request = transferRequest, request.status == .pending else {
            return
        }
        mediaStatus = MediaStatus.canceled.rawValue
        client.runTaskIgnoringLifecycleInterruption(category: "Chat") {
            try await client.attachmentTransfers.cancel(request.id)
        }
    }
    
}

enum ProgressUnit {
    case byte
    case kb
    case mb
    
    init(sizeInBytes: Int64) {
        if sizeInBytes < 1024 {
            self = .byte
        } else {
            let sizeInKB = sizeInBytes / 1024
            if sizeInKB <= 1024 {
                self = .kb
            } else {
                self = .mb
            }
        }
    }
}

extension AttachmentLoadingViewModel where Self: MessageViewModel {
    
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
        }
    }
    
    var sizeRepresentation: String {
        let size = message.mediaSize ?? 0
        let unit = ProgressUnit(sizeInBytes: size)
        if let progress = progress {
            let finishedBytes = Int64(progress * Double(size))
            return "\(sizeRepresentation(ofSizeInBytes: finishedBytes, unit: unit)) / \(sizeRepresentation(ofSizeInBytes: size, unit: unit))"
        } else {
            return sizeRepresentation(ofSizeInBytes: size, unit: unit)
        }
    }
    
    func updateOperationButtonStyle() {
        let shouldUpload = transferRequest?.isUpload == true
        if let mediaStatus = mediaStatus {
            switch mediaStatus {
            case MediaStatus.pending.rawValue:
                if progress != nil || shouldUpload {
                    operationButtonStyle = .busy(progress: progress ?? 0)
                } else {
                    fallthrough
                }
            case MediaStatus.canceled.rawValue:
                if shouldUpload {
                    operationButtonStyle = .upload
                } else {
                    operationButtonStyle = .download
                }
            case MediaStatus.done.rawValue, MediaStatus.read.rawValue:
                operationButtonStyle = .finished(showPlayIcon: showPlayIconOnMediaStatusDone)
            case MediaStatus.expired.rawValue:
                operationButtonStyle = .expired
            default:
                break
            }
        } else {
            operationButtonStyle = .finished(showPlayIcon: showPlayIconOnMediaStatusDone)
        }
    }
    
    private func sizeRepresentation(ofSizeInBytes size: Int64, unit: ProgressUnit) -> String {
        switch unit {
        case .byte:
            return "\(size) Bytes"
        case .kb:
            return "\(size / 1024) KB"
        case .mb:
            return "\(size / 1024 / 1024) MB"
        }
    }
    
}
