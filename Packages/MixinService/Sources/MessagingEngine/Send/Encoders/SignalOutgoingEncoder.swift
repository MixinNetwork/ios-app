import Foundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

struct SignalOutgoingEncoder: OutgoingMessageEncoder {
    
    let supportedCategories: [MessageCategory] = MessageCategory.supportedSignalContentCategories
    
    private let signalEngine: SignalProtocolEngine
    private let signalCoordinator: SignalSessionCoordinator
    
    init(
        signalEngine: SignalProtocolEngine,
        signalCoordinator: SignalSessionCoordinator,
    ) {
        self.signalEngine = signalEngine
        self.signalCoordinator = signalCoordinator
    }
    
    func encode(context: OutgoingEncodeContext) async throws -> OutgoingEncodeOutcome {
        let conversationID = context.message.conversationID
        let (encrypted, checksum) = try await signalCoordinator.encryptOutgoingMessage(
            conversationID: conversationID,
            plaintext: Data(context.content.utf8),
            deadline: context.deadline,
        )
        let expireIn = context.expireIn
        let param = BlazeMessageParam(
            conversationID: conversationID,
            category: context.message.category,
            dataBase64: encrypted,
            status: MessageStatus.sent.rawValue,
            messageID: context.message.messageID,
            quoteMessageID: context.message.quoteMessageID,
            conversationChecksum: checksum,
            expireIn: expireIn > 0 ? expireIn : nil,
        )
        return .encoded(param)
    }
    
    func encodeResend(
        message: Message,
        content: String,
        recipientID: String,
        sessionID: String?,
        resendMessageID: String,
        deadline: ContinuousClock.Instant?,
    ) async throws -> BlazeMessageParam? {
        let hasSession = try await signalCoordinator.ensurePairwiseSession(
            recipientID: recipientID,
            sessionID: sessionID,
            deadline: deadline,
        )
        guard hasSession else {
            return nil
        }
        let encrypted = try await signalEngine.encryptSessionMessage(
            plaintext: Data(content.utf8),
            recipientID: recipientID,
            sessionID: sessionID,
            resendMessageID: message.messageID,
        )
        return BlazeMessageParam(
            conversationID: message.conversationID,
            recipientID: recipientID,
            category: message.category,
            dataBase64: encrypted,
            status: MessageStatus.sent.rawValue,
            messageID: resendMessageID,
            quoteMessageID: message.quoteMessageID,
            sessionID: sessionID,
        )
    }
    
}
