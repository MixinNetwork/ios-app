import Foundation

public struct AttachmentID: Hashable, Sendable {
    
    public let transcriptID: String?
    public let messageID: String
    
    public init(transcriptID: String?, messageID: String) {
        self.transcriptID = transcriptID
        self.messageID = messageID
    }
    
}

public enum AttachmentPriority: Int, Sendable {
    case recovery
    case automatic
    case visible
    case userInitiated
}
