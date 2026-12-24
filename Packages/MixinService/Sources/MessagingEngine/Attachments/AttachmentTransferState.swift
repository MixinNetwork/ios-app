import Foundation

public enum AttachmentTransferState: Sendable, Equatable {
    case idle
    case queued
    case uploading(progress: Double)
    case downloading(progress: Double)
    case completed(URL)
    case cancelled
    case expired
    case failed(MessagingEngineError)
}
