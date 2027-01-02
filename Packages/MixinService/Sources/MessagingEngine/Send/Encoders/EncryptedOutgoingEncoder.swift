import Foundation
import MessagingCrypto
import MixinFoundation
import MixinStorage
import MixinTransport

struct EncryptedOutgoingEncoder: OutgoingMessageEncoder {
    
    let supportedCategories: [MessageCategory] = MessageCategory.supportedEncryptedContentCategories
    
    private let account: MessagingAccountContext
    private let sessionPrivateKey: Ed25519PrivateKey
    private let userStore: UserStore
    private let conversationSynchronizer: ConversationSynchronizer
    private let logger: MixinLogger
    
    init(
        account: MessagingAccountContext,
        sessionPrivateKey: Ed25519PrivateKey,
        userStore: UserStore,
        conversationSynchronizer: ConversationSynchronizer,
        logger: MixinLogger,
    ) {
        self.account = account
        self.sessionPrivateKey = sessionPrivateKey
        self.userStore = userStore
        self.conversationSynchronizer = conversationSynchronizer
        self.logger = logger
    }
    
    func encode(context: OutgoingEncodeContext) async throws -> OutgoingEncodeOutcome {
        let conversationID = context.message.conversationID
        guard let category = MessageCategory(rawValue: context.message.category),
              let plainFallback = category.plainFallback
        else {
            throw MessagingEngineError.encodingFailed
        }
        
        func loadSnapshot() async throws -> UserStore.EncryptedSendSnapshot {
            guard let snapshot = try await userStore.participantSessions.fetchEncryptedSendSnapshot(
                conversationID: conversationID,
                recipientID: context.recipientID,
                accountUserID: account.userID,
                loginSessionID: account.sessionID,
            ) else {
                throw MessagingEngineError.invalidMessage("Encrypted message recipient is unavailable")
            }
            return snapshot
        }
        
        var snapshot = try await loadSnapshot()
        if snapshot.remoteSession == nil ||
            (snapshot.extensionSessionID != nil && snapshot.extensionSession?.publicKey?.isEmpty != false)
        {
            _ = try await conversationSynchronizer.syncConversation(conversationID: conversationID)
            snapshot = try await loadSnapshot()
        }
        let checksum = ConversationChecksumCalculator.checksum(sessionIDs: snapshot.sessionIDs)
        let plaintextData: Data? = if category.usesBase64ContentPayload {
            Data(base64Encoded: context.content)
        } else {
            Data(context.content.utf8)
        }
        guard let plaintextData,
              let remotePublicKeyBase64 = snapshot.remoteSession?.publicKey,
              !remotePublicKeyBase64.isEmpty,
              let remotePublicKey = Data(base64URLEncoded: remotePublicKeyBase64),
              let remoteSessionIDString = snapshot.remoteSession?.sessionID,
              let remoteSessionID = UUID(uuidString: remoteSessionIDString)
        else {
            logger.warning(
                category: "EncryptedOutgoingEncoder",
                message: "Missing or invalid bot session key; falling back to PLAIN",
                metadata: [
                    "conversationID": conversationID,
                    "messageID": context.message.messageID,
                    "fallback": plainFallback.rawValue,
                ],
            )
            return .fallbackToPlain(plainFallback, checksum: checksum)
        }
        
        let extensionSession: EncryptedProtocol.ExtensionSession?
        if let rawExtensionSessionID = snapshot.extensionSessionID {
            if let extensionSessionID = UUID(uuidString: rawExtensionSessionID),
               let extensionPublicKeyBase64 = snapshot.extensionSession?.publicKey,
               let extensionPublicKey = Data(base64URLEncoded: extensionPublicKeyBase64),
               extensionPublicKey.count == Ed25519PublicKey.keyByteCount
            {
                extensionSession = EncryptedProtocol.ExtensionSession(
                    id: extensionSessionID,
                    publicKey: extensionPublicKey,
                )
            } else {
                logger.warning(
                    category: "EncryptedOutgoingEncoder",
                    message: "Missing or invalid extension session key; encrypting for the bot only",
                    metadata: [
                        "conversationID": conversationID,
                        "messageID": context.message.messageID,
                        "extensionSessionID": rawExtensionSessionID,
                    ],
                )
                extensionSession = nil
            }
        } else {
            extensionSession = nil
        }
        
        let ciphertext: Data
        do {
            ciphertext = try EncryptedProtocol.encrypt(
                plaintextData,
                with: sessionPrivateKey,
                remotePublicKey: remotePublicKey,
                remoteSessionID: remoteSessionID,
                extensionSession: extensionSession,
            )
        } catch .invalidPublicKey {
            logger.warning(
                category: "EncryptedOutgoingEncoder",
                message: "Invalid public key length for ENCRYPTED message; falling back to PLAIN",
                metadata: [
                    "conversationID": conversationID,
                    "messageID": context.message.messageID,
                    "fallback": plainFallback.rawValue,
                ],
            )
            return .fallbackToPlain(plainFallback, checksum: checksum)
        } catch {
            throw MessagingEngineError.encodingFailed
        }
        
        let expireIn = context.expireIn
        let param = BlazeMessageParam(
            conversationID: conversationID,
            category: context.message.category,
            dataBase64: ciphertext.base64RawURLEncodedString(),
            status: MessageStatus.sent.rawValue,
            messageID: context.message.messageID,
            quoteMessageID: context.message.quoteMessageID,
            conversationChecksum: checksum,
            expireIn: expireIn > 0 ? expireIn : nil,
        )
        return .encoded(param)
    }
    
}
