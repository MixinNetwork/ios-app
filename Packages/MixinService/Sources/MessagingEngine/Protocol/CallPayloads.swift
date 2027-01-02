import Foundation
import MixinFoundation
import MixinTransport

public struct WebRTCSignalRequest: Sendable, Equatable {
    
    public let messageID: String
    public let conversationID: String
    public let recipientID: String
    public let category: MessageCategory
    /// Plain UTF-8 JSON payload (SDP or ICE candidates). Encoded as Base64 on the wire.
    public let content: String?
    public let quoteMessageID: String?
    
    public init(
        messageID: String,
        conversationID: String,
        recipientID: String,
        category: MessageCategory,
        content: String?,
        quoteMessageID: String?,
    ) {
        self.messageID = messageID
        self.conversationID = conversationID
        self.recipientID = recipientID
        self.category = category
        self.content = content
        self.quoteMessageID = quoteMessageID
    }
    
    func makeBlazeMessageParam(conversationChecksum: String?) -> BlazeMessageParam {
        let encodedData = content.map { Data($0.utf8).base64RawURLEncodedString() }
        let normalizedQuoteID = quoteMessageID.flatMap { $0.isEmpty ? nil : $0 }
        return BlazeMessageParam(
            conversationID: conversationID,
            recipientID: recipientID,
            category: category.rawValue,
            dataBase64: encodedData,
            messageID: messageID,
            quoteMessageID: normalizedQuoteID,
            conversationChecksum: conversationChecksum,
        )
    }
    
}

public struct KrakenRequest: Sendable, Equatable {
    
    public enum Action: Sendable, Equatable, CustomDebugStringConvertible {
        
        case invite(recipientIDs: [String])
        case publish(sdp: String)
        case subscribe
        case answer(sdp: String)
        /// Plain UTF-8 JSON representation of an ICE candidate. Encoded as Base64 on the wire.
        case trickle(candidate: String)
        case end
        case cancel
        case decline(recipientID: String)
        case restart(sdp: String)
        
        public var debugDescription: String {
            switch self {
            case let .invite(recipientIDs):
                "invite \(recipientIDs)"
            case .publish:
                "publish"
            case .subscribe:
                "subscribe"
            case .answer:
                "answer"
            case .trickle:
                "trickle"
            case .end:
                "end"
            case .cancel:
                "cancel"
            case let .decline(recipientID):
                "decline \(recipientID)"
            case .restart:
                "restart"
            }
        }
        
    }
    
    public let callUUID: UUID
    public let conversationID: String
    public let trackID: String?
    public let action: Action
    
    public init(
        callUUID: UUID,
        conversationID: String,
        trackID: String?,
        action: Action,
    ) {
        self.callUUID = callUUID
        self.conversationID = conversationID
        self.trackID = trackID
        self.action = action
    }
    
    func makeBlazeMessageParam(
        messageID: String,
        conversationChecksum: String?,
    ) -> BlazeMessageParam {
        let category: MessageCategory
        var jsep: String?
        var recipientID: String?
        var recipientIDs: [String]?
        var candidate: String?
        switch action {
        case let .invite(ids):
            category = .krakenInvite
            recipientIDs = ids
        case let .publish(sdp):
            category = .krakenPublish
            jsep = Data(sdp.utf8).base64EncodedString()
        case .subscribe:
            category = .krakenSubscribe
        case let .answer(sdp):
            category = .krakenAnswer
            jsep = Data(sdp.utf8).base64EncodedString()
        case let .trickle(candidateJSON):
            category = .krakenTrickle
            candidate = Data(candidateJSON.utf8).base64EncodedString()
        case .end:
            category = .krakenEnd
        case .cancel:
            category = .krakenCancel
        case let .decline(id):
            category = .krakenDecline
            recipientID = id
        case let .restart(sdp):
            category = .krakenRestart
            jsep = Data(sdp.utf8).base64EncodedString()
        }
        return BlazeMessageParam(
            conversationID: conversationID,
            recipientID: recipientID,
            category: category.rawValue,
            messageID: messageID,
            conversationChecksum: conversationChecksum,
            trackID: trackID,
            jsep: jsep,
            recipientIDs: recipientIDs,
            candidate: candidate,
        )
    }
    
}

public struct KrakenPublishResponse: Sendable, Equatable, Codable {
    
    public let trackID: String
    public let jsep: String
    
    public var decodedSDP: String? {
        guard let data = Data(base64Encoded: jsep) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
    
    public init(
        trackID: String,
        jsep: String,
    ) {
        self.trackID = trackID
        self.jsep = jsep
    }
    
    public static func decode(from data: BlazeMessageData) -> KrakenPublishResponse? {
        guard let responseData = Data(base64URLEncoded: data.dataBase64) else {
            return nil
        }
        return try? JSONDecoder.default.decode(KrakenPublishResponse.self, from: responseData)
    }
    
    private enum CodingKeys: String, CodingKey {
        case trackID = "track_id"
        case jsep
    }
    
}

public struct IncomingCallSignal: Sendable, Equatable {
    
    public let blazeData: BlazeMessageData
    public let category: MessageCategory
    public let fromPendingHandoff: Bool
    
    public var messageID: String {
        blazeData.messageID
    }
    
    public var conversationID: String {
        blazeData.conversationID
    }
    
    public var userID: String {
        blazeData.userID
    }
    
    public var sessionID: String {
        blazeData.sessionID
    }
    
    public var quoteMessageID: String {
        blazeData.quoteMessageID
    }
    
    public var createdAt: String {
        blazeData.createdAt
    }
    
    public var source: String {
        blazeData.source
    }
    
    public var decodedContent: String? {
        guard !blazeData.dataBase64.isEmpty,
              let raw = Data(base64URLEncoded: blazeData.dataBase64)
        else {
            return nil
        }
        return String(data: raw, encoding: .utf8)
    }
    
    public init(
        blazeData: BlazeMessageData,
        category: MessageCategory,
        fromPendingHandoff: Bool,
    ) {
        self.blazeData = blazeData
        self.category = category
        self.fromPendingHandoff = fromPendingHandoff
    }
    
}

public struct LocalCallHistoryDraft: Sendable, Equatable {
    
    public let messageID: String
    public let conversationID: String
    public let userID: String
    public let category: MessageCategory
    public let mediaDuration: Int64?
    public let status: MessageStatus
    public let quoteMessageID: String?
    public let createdAt: String?
    
    /// Whether the message expires with the conversation. Missed calls and group call notices don't.
    public let isDisappearing: Bool
    
    public init(
        messageID: String,
        conversationID: String,
        userID: String,
        category: MessageCategory,
        mediaDuration: Int64?,
        status: MessageStatus,
        quoteMessageID: String?,
        createdAt: String?,
        isDisappearing: Bool,
    ) {
        self.messageID = messageID
        self.conversationID = conversationID
        self.userID = userID
        self.category = category
        self.mediaDuration = mediaDuration
        self.status = status
        self.quoteMessageID = quoteMessageID
        self.createdAt = createdAt
        self.isDisappearing = isDisappearing
    }
    
    public static func groupCall(
        conversationID: String,
        userID: String,
        category: MessageCategory,
        createdAt: String,
    ) -> LocalCallHistoryDraft {
        LocalCallHistoryDraft(
            messageID: UUID().uuidString.lowercased(),
            conversationID: conversationID,
            userID: userID,
            category: category,
            mediaDuration: nil,
            status: .read,
            quoteMessageID: nil,
            createdAt: createdAt,
            isDisappearing: false,
        )
    }
    
}
