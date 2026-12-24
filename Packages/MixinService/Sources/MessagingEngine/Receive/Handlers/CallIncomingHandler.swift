import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

struct CallIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [
        .webRTCAudioOffer,
        .webRTCAudioAnswer,
        .webRTCAudioCancel,
        .webRTCAudioDecline,
        .webRTCAudioBusy,
        .webRTCAudioFailed,
        .webRTCAudioEnd,
        .webRTCICECandidate,
        .krakenInvite,
        .krakenPublish,
        .krakenSubscribe,
        .krakenAnswer,
        .krakenTrickle,
        .krakenEnd,
        .krakenCancel,
        .krakenDecline,
        .krakenRestart,
    ]
    
    private let process: ProcessProfile
    
    init(process: ProcessProfile) {
        self.process = process
    }
    
    func handle(context: IncomingMessageContext) async throws -> IncomingHandleOutcome {
        let data = context.blazeData
        guard let category = MessageCategory(rawValue: data.category), category.isCall else {
            let transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: data.messageID,
                ackMessageID: data.messageID,
                ackStatus: .delivered,
            )
            return IncomingHandleOutcome(transaction: transaction, events: [])
        }
        
        switch process {
        case .mainApp:
            let transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: data.messageID,
                ackMessageID: data.messageID,
                ackStatus: .delivered,
            )
            let signal = IncomingCallSignal(
                blazeData: data,
                category: category,
                fromPendingHandoff: false,
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [.callSignalReceived(signal)],
            )
            
        case .notificationService:
            if category == .webRTCAudioCancel, !data.quoteMessageID.isEmpty {
                let createdAt = data.createdAt.isEmpty
                    ? DateFormatter.iso8601Full.string(from: Date())
                    : data.createdAt
                let message = Message(
                    messageID: data.quoteMessageID,
                    conversationID: data.conversationID,
                    userID: data.userID,
                    category: MessageCategory.webRTCAudioCancel.rawValue,
                    content: nil,
                    mediaURL: nil,
                    mediaMimeType: nil,
                    mediaSize: nil,
                    mediaDuration: 0,
                    mediaWidth: nil,
                    mediaHeight: nil,
                    mediaHash: nil,
                    mediaKey: nil,
                    mediaDigest: nil,
                    mediaStatus: nil,
                    mediaWaveform: nil,
                    thumbImage: nil,
                    thumbURL: nil,
                    status: MessageStatus.delivered.rawValue,
                    action: nil,
                    participantID: nil,
                    snapshotID: nil,
                    name: nil,
                    stickerID: nil,
                    sharedUserID: nil,
                    quoteMessageID: nil,
                    quoteContent: nil,
                    createdAt: createdAt,
                    albumID: nil,
                    caption: nil,
                )
                let transaction = UserStore.IncomingMessageTransaction(
                    participantSessionToEnsure: context.participantSessionToEnsure,
                    message: message,
                    isRedecrypt: false,
                    transcriptMessages: [],
                    mentionsJSON: nil,
                    mentionsHasRead: false,
                    accountUserID: context.account.userID,
                    expireIn: 0,
                    historyMessageID: data.messageID,
                    recalledMessageID: nil,
                    recalledActorUserID: nil,
                    readMessageIDs: [],
                    readExpireAtByMessageID: [:],
                    mentionReadMessageIDs: [],
                    pinMutation: nil,
                    systemMutations: [],
                    resendRecords: [],
                    jobs: [Job.makeAckJob(messageID: data.messageID, status: .delivered)],
                )
                return IncomingHandleOutcome(
                    transaction: transaction,
                    events: [
                        .messageInserted(
                            messageID: message.messageID,
                            conversationID: message.conversationID,
                            origin: context.eventOrigin,
                        ),
                    ],
                )
            }
            
            var jobs: [Job] = [Job.makeAckJob(messageID: data.messageID, status: .delivered)]
            if category != .webRTCAudioCancel {
                jobs.append(try Job.makePendingWebRTCJob(data: data))
            }
            let transaction = UserStore.IncomingMessageTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                message: nil,
                isRedecrypt: false,
                transcriptMessages: [],
                mentionsJSON: nil,
                mentionsHasRead: false,
                accountUserID: nil,
                expireIn: 0,
                historyMessageID: data.messageID,
                recalledMessageID: nil,
                recalledActorUserID: nil,
                readMessageIDs: [],
                readExpireAtByMessageID: [:],
                mentionReadMessageIDs: [],
                pinMutation: nil,
                systemMutations: [],
                resendRecords: [],
                jobs: jobs,
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
            
        case .shareExtension:
            let transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: data.messageID,
                ackMessageID: data.messageID,
                ackStatus: .delivered,
            )
            return IncomingHandleOutcome(transaction: transaction, events: [])
        }
    }
    
}
