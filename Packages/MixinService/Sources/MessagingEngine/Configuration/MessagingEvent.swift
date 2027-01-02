import Foundation
import MixinTransport

public enum MessagingFatalEvent: Sendable, Equatable {
    case webSocket(WebSocketClient.FatalEvent)
    case http(HTTPClient.FatalEvent)
}

public enum MessagingEvent: Sendable, Equatable {
    public enum Origin: Sendable, Equatable {
        case local
        case blaze(source: String, silentNotification: Bool)
    }
    
    public enum AttachmentTransferDirection: Sendable, Equatable {
        case upload
        case download
    }
    
    case messageInserted(messageID: String, conversationID: String, origin: Origin)
    case messageRedecrypted(messageID: String, conversationID: String, origin: Origin)
    case messageStatusUpdated(messageID: String, status: MessageStatus)
    case messageMediaStatusUpdated(messageID: String, conversationID: String, mediaStatus: MediaStatus, mediaURL: String?)
    case transcriptMediaStatusUpdated(transcriptID: String, messageID: String, mediaStatus: MediaStatus, mediaURL: String?)
    case attachmentTransferProgress(transcriptID: String?, messageID: String, conversationID: String?, direction: AttachmentTransferDirection, progress: Double)
    case messagesDeleted(conversationID: String, messageIDs: [String])
    case messagesExpired(conversationID: String, messageIDs: [String])
    case messageRecalled(messageID: String, conversationID: String, actorUserID: String)
    case messagesPinned(conversationID: String, messageIDs: [String], noticeMessageID: String)
    case messagesUnpinned(conversationID: String, messageIDs: [String])
    case mentionsMarkedRead(messageIDs: [String])
    case conversationMarkedRead(conversationID: String)
    case conversationSynced(conversationID: String)
    case groupParticipantsChanged(conversationID: String)
    case conversationStatusChanged(conversationID: String, status: ConversationStatus)
    case conversationExpireInChanged(conversationID: String, expireIn: Int64)
    case extensionSessionChanged(sessionID: String?)
    case usersUpdated(userIDs: [String])
    case circleUpdated(circleID: String)
    case circleDeleted(circleID: String)
    case circleConversationsChanged(circleID: String)
    case stickerSynced(stickerID: String)
    case legacySnapshotReceived(assetID: String)
    case safeSnapshotReceived(snapshotID: String, assetID: String, inscriptionHash: String?)
    case inscriptionSynced(inscriptionHash: String, messageID: String?, snapshotID: String?)
    case deviceTransferCommandReceived(data: Data, sessionID: String)
    case callSignalReceived(IncomingCallSignal)
    case senderKeyChanged(conversationID: String, userID: String, sessionID: String)
    case syncProgress(remainingCount: Int)
    case connectionStateChanged(WebSocketClient.State)
    case fatal(MessagingFatalEvent)
}
