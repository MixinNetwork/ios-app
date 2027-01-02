import Foundation
import MessagingCrypto
import MixinFoundation
import MixinTransport

public enum PlainDataAction: String, Sendable, Equatable, Codable {
    case resendKey = "RESEND_KEY"
    case noKey = "NO_KEY"
    case resendMessages = "RESEND_MESSAGES"
    case acknowledgeMessageReceipts = "ACKNOWLEDGE_MESSAGE_RECEIPTS"
    case deviceTransfer = "DEVICE_TRANSFER"
}

public struct PlainJSONMessagePayload: Sendable, Equatable, Codable {
    
    public let action: String
    public let messages: [String]?
    public let messageID: String?
    public let ackMessages: [TransferMessage]?
    public let content: String?
    
    public init(
        action: String,
        messages: [String]?,
        messageID: String?,
        ackMessages: [TransferMessage]?,
        content: String?,
    ) {
        self.action = action
        self.messages = messages
        self.messageID = messageID
        self.ackMessages = ackMessages
        self.content = content
    }
    
    private enum CodingKeys: String, CodingKey {
        case action
        case messages
        case messageID = "message_id"
        case ackMessages = "ack_messages"
        case content
    }
    
}

extension ConsumeSignalKeyResponse {
    
    public enum BundleConversionError: Error, Sendable, Equatable {
        case invalidIdentityKey
        case invalidSignedPreKey
        case invalidSignedPreKeySignature
        /// Signal refused the keys, for example because the signature doesn't match.
        case rejected
    }
    
    public func makePreKeyBundle() throws(BundleConversionError) -> SignalPreKeyBundle {
        guard let identityKeyPublic = Data(base64Encoded: identityKey), !identityKeyPublic.isEmpty else {
            throw .invalidIdentityKey
        }
        guard let signedPreKeyPublic = Data(base64Encoded: signedPreKey.publicKey), !signedPreKeyPublic.isEmpty else {
            throw .invalidSignedPreKey
        }
        guard let signedPreKeySignature = Data(base64Encoded: signedPreKey.signature), !signedPreKeySignature.isEmpty else {
            throw .invalidSignedPreKeySignature
        }
        // The one-time key is optional. Go on without an invalid one, like Android.
        let preKeyPublic: Data? = if let rawPreKey = oneTimePreKey.publicKey, !rawPreKey.isEmpty {
            Data(base64Encoded: rawPreKey)
        } else {
            nil
        }
        return SignalPreKeyBundle(
            registrationID: registrationID,
            deviceID: SignalProtocolEngine.convertSessionIDToDeviceID(sessionID),
            preKeyID: oneTimePreKey.keyID,
            preKeyPublic: preKeyPublic,
            signedPreKeyID: signedPreKey.keyID,
            signedPreKeyPublic: signedPreKeyPublic,
            signedPreKeySignature: signedPreKeySignature,
            identityKeyPublic: identityKeyPublic,
        )
    }
    
}

public struct SystemConversationMessagePayload: Sendable, Equatable, Codable {
    
    public let action: String
    public let participantID: String?
    public let userID: String?
    public let role: String?
    public let expireIn: Int64?
    
    public init(
        action: String,
        participantID: String?,
        userID: String?,
        role: String?,
        expireIn: Int64?,
    ) {
        self.action = action
        self.participantID = participantID
        self.userID = userID
        self.role = role
        self.expireIn = expireIn
    }
    
    private enum CodingKeys: String, CodingKey {
        case action
        case userID = "user_id"
        case participantID = "participant_id"
        case role
        case expireIn = "expire_in"
    }
    
}

public struct SystemUserMessagePayload: Sendable, Equatable, Codable {
    
    public let action: String
    public let userID: String
    
    public init(
        action: String,
        userID: String,
    ) {
        self.action = action
        self.userID = userID
    }
    
    private enum CodingKeys: String, CodingKey {
        case action
        case userID = "user_id"
    }
    
}

public struct SystemCircleMessagePayload: Sendable, Equatable, Codable {
    
    public let action: String
    public let circleID: String
    public let conversationID: String?
    public let userID: String?
    
    public init(
        action: String,
        circleID: String,
        conversationID: String?,
        userID: String?,
    ) {
        self.action = action
        self.circleID = circleID
        self.conversationID = conversationID
        self.userID = userID
    }
    
    public func resolvedConversationID(accountUserID: String) -> String? {
        if let conversationID, !conversationID.isEmpty {
            return conversationID
        }
        if let userID, !userID.isEmpty {
            return UUID.uniqueObjectIDString(sorting: [userID, accountUserID])
        }
        return nil
    }
    
    private enum CodingKeys: String, CodingKey {
        case action
        case circleID = "circle_id"
        case conversationID = "conversation_id"
        case userID = "user_id"
    }
    
}

public struct SystemSessionMessagePayload: Sendable, Equatable, Codable {
    
    public let action: String
    public let userID: String
    public let sessionID: String
    public let publicKey: String?
    
    public init(
        action: String,
        userID: String,
        sessionID: String,
        publicKey: String?,
    ) {
        self.action = action
        self.userID = userID
        self.sessionID = sessionID
        self.publicKey = publicKey
    }
    
    private enum CodingKeys: String, CodingKey {
        case action
        case userID = "user_id"
        case sessionID = "session_id"
        case publicKey = "public_key"
    }
    
}

public struct TransferRecallData: Sendable, Equatable, Codable {
    
    public let messageID: String
    
    public init(messageID: String) {
        self.messageID = messageID
    }
    
    private enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
    }
    
}

public struct TransferPinData: Sendable, Equatable, Codable {
    
    public let action: String
    public let messageIDs: [String]
    
    public init(
        action: String,
        messageIDs: [String],
    ) {
        self.action = action
        self.messageIDs = messageIDs
    }
    
    private enum CodingKeys: String, CodingKey {
        case action
        case messageIDs = "message_ids"
    }
    
}

public struct PinMessageLocalContent: Sendable, Equatable, Codable {
    
    public let category: String
    public let content: String?
    
    public init(
        category: String,
        content: String?,
    ) {
        self.category = category
        self.content = content
    }
    
}
