import Foundation
import MixinFoundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

struct SystemSessionIncomingHandler: IncomingCategoryHandler {
    
    let supportedCategories: [MessageCategory] = [.systemSession]
    
    private let signalEngine: SignalProtocolEngine
    private let userDefaults: AccountUserDefaults
    private let jobScheduler: JobScheduler
    private let logger: MixinLogger
    
    init(
        signalEngine: SignalProtocolEngine,
        userDefaults: AccountUserDefaults,
        jobScheduler: JobScheduler,
        logger: MixinLogger,
    ) {
        self.signalEngine = signalEngine
        self.userDefaults = userDefaults
        self.jobScheduler = jobScheduler
        self.logger = logger
    }
    
    func handle(context: IncomingMessageContext) async throws -> IncomingHandleOutcome {
        let data = context.blazeData
        var transaction = IncomingHandleOutcome.emptyTransaction(
            participantSessionToEnsure: context.participantSessionToEnsure,
            historyMessageID: data.messageID,
            ackMessageID: data.messageID,
            ackStatus: .read,
        )
        guard let decoded = Data(base64URLEncoded: data.dataBase64),
              let payload = try? JSONDecoder.default.decode(SystemSessionMessagePayload.self, from: decoded)
        else {
            logger.debug(
                category: "SystemSessionIncomingHandler",
                message: "Dropping malformed SYSTEM_SESSION payload",
                metadata: ["messageID": data.messageID],
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
        
        switch payload.action {
        case SystemSessionMessageAction.provision.rawValue:
            try await signalEngine.deleteSessions(for: payload.userID)
            transaction.systemMutations = [
                .provisionExtensionSession(
                    loginID: context.account.sessionID,
                    userID: payload.userID,
                    sessionID: payload.sessionID,
                    publicKey: payload.publicKey,
                    createdAt: DateFormatter.iso8601Full.string(from: Date()),
                ),
            ]
            _ = try await jobScheduler.submit(transaction)
            logger.info(
                category: "SystemSessionIncomingHandler",
                message: "Desktop extension session provisioned",
                metadata: ["sessionID": payload.sessionID],
            )
            return IncomingHandleOutcome(
                transaction: nil,
                events: [.extensionSessionChanged(sessionID: payload.sessionID)],
            )
            
        case SystemSessionMessageAction.destroy.rawValue:
            guard userDefaults.account[.extensionSession] == payload.sessionID else {
                return IncomingHandleOutcome(
                    transaction: transaction,
                    events: [],
                )
            }
            try await signalEngine.deleteSessions(for: payload.userID)
            transaction.systemMutations = [
                .destroyExtensionSession(
                    loginID: context.account.sessionID,
                    userID: payload.userID,
                    sessionID: payload.sessionID,
                ),
            ]
            _ = try await jobScheduler.submit(transaction)
            logger.info(
                category: "SystemSessionIncomingHandler",
                message: "Desktop extension session destroyed",
                metadata: ["sessionID": payload.sessionID],
            )
            return IncomingHandleOutcome(
                transaction: nil,
                events: [.extensionSessionChanged(sessionID: nil)],
            )
            
        default:
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        }
    }
    
}
