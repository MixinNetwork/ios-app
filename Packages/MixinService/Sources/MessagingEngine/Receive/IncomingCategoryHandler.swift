import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

struct IncomingMessageContext: Sendable {
    
    let blazeData: BlazeMessageData
    let account: MessagingAccountContext
    let needsConversationSync: Bool
    let shouldEnsureParticipantSession: Bool
    
    var eventOrigin: MessagingEvent.Origin {
        .blaze(source: blazeData.source, silentNotification: blazeData.silentNotification)
    }
    
    var initialMessageStatus: MessageStatus {
        blazeData.userID == account.userID ? .sent : .delivered
    }
    
    var participantSessionToEnsure: ParticipantSession? {
        guard shouldEnsureParticipantSession, !blazeData.sessionID.isEmpty else {
            return nil
        }
        return ParticipantSession(
            conversationID: blazeData.conversationID,
            userID: blazeData.userID,
            sessionID: blazeData.sessionID,
            sentToServer: nil,
            createdAt: DateFormatter.iso8601Full.string(from: Date()),
            publicKey: nil,
        )
    }
    
}

enum IncomingPostCommitAction: Sendable, Equatable {
    case syncUsers([String])
    case syncStickers([String])
    case autoDownloadAudio(messageID: String)
    case checkExpiredMessages
}

struct IncomingHandleOutcome: Sendable {
    
    let transaction: UserStore.IncomingMessageTransaction?
    let events: [MessagingEvent]
    let postCommitActions: [IncomingPostCommitAction]
    
    init(
        transaction: UserStore.IncomingMessageTransaction?,
        events: [MessagingEvent],
    ) {
        self.transaction = transaction
        self.events = events
        self.postCommitActions = []
    }
    
    init(
        transaction: UserStore.IncomingMessageTransaction?,
        events: [MessagingEvent],
        postCommitActions: [IncomingPostCommitAction],
    ) {
        self.transaction = transaction
        self.events = events
        self.postCommitActions = postCommitActions
    }
    
    static func emptyTransaction(
        participantSessionToEnsure: ParticipantSession?,
        historyMessageID: String?,
        ackMessageID: String,
        ackStatus: MessageStatus,
    ) -> UserStore.IncomingMessageTransaction {
        UserStore.IncomingMessageTransaction(
            participantSessionToEnsure: participantSessionToEnsure,
            message: nil,
            isRedecrypt: false,
            transcriptMessages: [],
            mentionsJSON: nil,
            mentionsHasRead: false,
            accountUserID: nil,
            expireIn: 0,
            historyMessageID: historyMessageID,
            recalledMessageID: nil,
            recalledActorUserID: nil,
            readMessageIDs: [],
            readExpireAtByMessageID: [:],
            mentionReadMessageIDs: [],
            pinMutation: nil,
            systemMutations: [],
            resendRecords: [],
            jobs: [Job.makeAckJob(messageID: ackMessageID, status: ackStatus)],
        )
    }
    
}

protocol IncomingCategoryHandler: Sendable {
    var supportedCategories: [MessageCategory] { get }
    func handle(context: IncomingMessageContext) async throws -> IncomingHandleOutcome
}

struct IncomingCategoryRegistry: Sendable {
    
    private let handlersByCategory: [MessageCategory: any IncomingCategoryHandler]
    
    init(handlers: [any IncomingCategoryHandler]) {
        var map: [MessageCategory: any IncomingCategoryHandler] = [:]
        for handler in handlers {
            for category in handler.supportedCategories {
                map[category] = handler
            }
        }
        self.handlersByCategory = map
    }
    
    func handler(for rawCategory: String) -> (any IncomingCategoryHandler)? {
        guard let category = MessageCategory(rawValue: rawCategory) else {
            return nil
        }
        return handlersByCategory[category]
    }
    
}
