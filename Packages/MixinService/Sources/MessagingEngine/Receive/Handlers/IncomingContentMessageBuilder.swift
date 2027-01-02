import Foundation
import MixinFoundation
import MixinStorage
import MixinTransport

enum IncomingContentMessageBuilder {
    
    enum PostCommitSyncRequirement: Sendable, Equatable {
        case sticker(String)
        case contactUser(String)
        case backgroundUsers([String])
        case backgroundStickers([String])
        case autoDownloadAudio(String)
    }
    
    struct SyncBuildResult: Sendable {
        let message: Message
        let transcriptMessages: [TranscriptMessage]
        let mentions: (mentionsJSON: Data, hasRead: Bool)?
        let postCommitSyncs: [PostCommitSyncRequirement]
    }
    
    enum AsyncBuildResult: Sendable {
        case message(
            Message,
            transcriptMessages: [TranscriptMessage],
            mentions: (mentionsJSON: Data, hasRead: Bool)?,
            postCommitSyncs: [PostCommitSyncRequirement],
        )
        case dropped
    }
    
    static func makeUnknownMessage(
        context: IncomingMessageContext,
        targetMessageID: String,
        senderID: String,
    ) -> Message {
        let data = context.blazeData
        return Message(
            messageID: targetMessageID,
            conversationID: data.conversationID,
            userID: senderID,
            category: data.category,
            content: Data(base64URLEncoded: data.dataBase64)?.base64EncodedString() ?? data.dataBase64,
            mediaURL: nil,
            mediaMimeType: nil,
            mediaSize: nil,
            mediaDuration: nil,
            mediaWidth: nil,
            mediaHeight: nil,
            mediaHash: nil,
            mediaKey: nil,
            mediaDigest: nil,
            mediaStatus: nil,
            mediaWaveform: nil,
            thumbImage: nil,
            thumbURL: nil,
            status: MessageStatus.unknown.rawValue,
            action: nil,
            participantID: nil,
            snapshotID: nil,
            name: nil,
            stickerID: nil,
            sharedUserID: nil,
            quoteMessageID: data.quoteMessageID.isEmpty ? nil : data.quoteMessageID,
            quoteContent: nil,
            createdAt: data.createdAt,
            albumID: nil,
            caption: nil,
        )
    }
    
    static func buildAsync(
        context: IncomingMessageContext,
        decryptedData: Data,
        userStore: UserStore,
        conversationSynchronizer: ConversationSynchronizer,
        logger: MixinLogger,
    ) async throws -> AsyncBuildResult {
        let data = context.blazeData
        let quoteMessageID = data.quoteMessageID.isEmpty ? nil : data.quoteMessageID
        let senderID = data.senderID
        
        if data.category.hasSuffix("_TEXT") || data.category.hasSuffix("_POST") {
            guard let text = String(data: decryptedData, encoding: .utf8) else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed UTF-8 message as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": data.messageID,
                    ],
                )
                return .message(
                    makeUnknownMessage(
                        context: context,
                        targetMessageID: data.messageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try await MessageMentionSupport.resolveIncomingMentions(
                content: text,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeContentMessage(
                messageID: data.messageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                content: text,
                stickerID: nil,
                sharedUserID: nil,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return .message(message, transcriptMessages: [], mentions: mentions, postCommitSyncs: [])
        }
        
        if data.category.hasSuffix("_IMAGE") || data.category.hasSuffix("_VIDEO") {
            guard let transfer = try? JSONDecoder.default.decode(TransferAttachmentData.self, from: decryptedData),
                  let width = transfer.width,
                  let height = transfer.height,
                  width > 0,
                  height > 0
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed image/video payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": data.messageID,
                    ],
                )
                return .message(
                    makeUnknownMessage(
                        context: context,
                        targetMessageID: data.messageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try await MessageMentionSupport.resolveIncomingMentions(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeMediaMessage(
                transfer: transfer,
                messageID: data.messageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return .message(message, transcriptMessages: [], mentions: mentions, postCommitSyncs: [])
        }
        
        if data.category.hasSuffix("_DATA") {
            guard let transfer = try? JSONDecoder.default.decode(TransferAttachmentData.self, from: decryptedData),
                  transfer.size > 0
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed file payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": data.messageID,
                    ],
                )
                return .message(
                    makeUnknownMessage(
                        context: context,
                        targetMessageID: data.messageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try await MessageMentionSupport.resolveIncomingMentions(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeMediaMessage(
                transfer: transfer,
                messageID: data.messageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return .message(message, transcriptMessages: [], mentions: mentions, postCommitSyncs: [])
        }
        
        if data.category.hasSuffix("_AUDIO") {
            guard let transfer = try? JSONDecoder.default.decode(TransferAttachmentData.self, from: decryptedData) else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed audio payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": data.messageID,
                    ],
                )
                return .message(
                    makeUnknownMessage(
                        context: context,
                        targetMessageID: data.messageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try await MessageMentionSupport.resolveIncomingMentions(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeMediaMessage(
                transfer: transfer,
                messageID: data.messageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return .message(
                message,
                transcriptMessages: [],
                mentions: mentions,
                postCommitSyncs: [.autoDownloadAudio(data.messageID)],
            )
        }
        
        if data.category.hasSuffix("_LIVE") {
            guard let live = try? JSONDecoder.default.decode(TransferLiveData.self, from: decryptedData) else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed live payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": data.messageID,
                    ],
                )
                return .message(
                    makeUnknownMessage(
                        context: context,
                        targetMessageID: data.messageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try await MessageMentionSupport.resolveIncomingMentions(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeLiveMessage(
                live: live,
                rawContent: String(data: decryptedData, encoding: .utf8),
                messageID: data.messageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return .message(message, transcriptMessages: [], mentions: mentions, postCommitSyncs: [])
        }
        
        if data.category.hasSuffix("_TRANSCRIPT") {
            guard let parsed = try await parseTranscriptAsync(
                decryptedData: decryptedData,
                transcriptID: data.messageID,
                accountUserID: context.account.userID,
                userStore: userStore,
            ) else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed transcript payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": data.messageID,
                    ],
                )
                return .message(
                    makeUnknownMessage(
                        context: context,
                        targetMessageID: data.messageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try await MessageMentionSupport.resolveIncomingMentions(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeTranscriptParentMessage(
                localContent: parsed.localContent,
                hasAttachment: parsed.hasAttachment,
                messageID: data.messageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return .message(
                message,
                transcriptMessages: parsed.children,
                mentions: mentions,
                postCommitSyncs: parsed.postCommitSyncs,
            )
        }
        
        if data.category.hasSuffix("_STICKER") {
            guard let stickerData = try? JSONDecoder.default.decode(TransferStickerData.self, from: decryptedData),
                  !stickerData.stickerID.isEmpty,
                  UUID(uuidString: stickerData.stickerID) != nil
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed sticker payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": data.messageID,
                    ],
                )
                return .message(
                    makeUnknownMessage(
                        context: context,
                        targetMessageID: data.messageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let stickerAvailable = try await conversationSynchronizer.syncStickerIfNeeded(
                stickerID: stickerData.stickerID,
            )
            guard stickerAvailable else {
                return .dropped
            }
            let message = makeContentMessage(
                messageID: data.messageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                content: nil,
                stickerID: stickerData.stickerID,
                sharedUserID: nil,
                quoteMessageID: nil,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return .message(message, transcriptMessages: [], mentions: nil, postCommitSyncs: [])
        }
        
        if data.category.hasSuffix("_CONTACT") {
            guard let contactData = try? JSONDecoder.default.decode(TransferContactData.self, from: decryptedData),
                  !contactData.userID.isEmpty,
                  UUID(uuidString: contactData.userID) != nil
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed contact payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": data.messageID,
                    ],
                )
                return .message(
                    makeUnknownMessage(
                        context: context,
                        targetMessageID: data.messageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let contactAvailable = try await conversationSynchronizer.syncContactUserIfNeeded(
                userID: contactData.userID,
            )
            guard contactAvailable else {
                return .dropped
            }
            let mentions = try await MessageMentionSupport.resolveIncomingMentions(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeContentMessage(
                messageID: data.messageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                content: nil,
                stickerID: nil,
                sharedUserID: contactData.userID,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return .message(message, transcriptMessages: [], mentions: mentions, postCommitSyncs: [])
        }
        
        if data.category.hasSuffix("_LOCATION") {
            guard (try? JSONDecoder.default.decode(LocationPayload.self, from: decryptedData)) != nil,
                  let content = String(data: decryptedData, encoding: .utf8)
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed location payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": data.messageID,
                    ],
                )
                return .message(
                    makeUnknownMessage(
                        context: context,
                        targetMessageID: data.messageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try await MessageMentionSupport.resolveIncomingMentions(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeContentMessage(
                messageID: data.messageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                content: content,
                stickerID: nil,
                sharedUserID: nil,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return .message(message, transcriptMessages: [], mentions: mentions, postCommitSyncs: [])
        }
        
        return .message(
            makeUnknownMessage(
                context: context,
                targetMessageID: data.messageID,
                senderID: senderID,
            ),
            transcriptMessages: [],
            mentions: nil,
            postCommitSyncs: [],
        )
    }
    
    static func buildSyncForSignal(
        context: IncomingMessageContext,
        plaintext: Data,
        targetMessageID: String,
        senderID: String,
        userStore: UserStore,
        logger: MixinLogger,
    ) throws -> SyncBuildResult {
        let data = context.blazeData
        let quoteMessageID = data.quoteMessageID.isEmpty ? nil : data.quoteMessageID
        
        if data.category.hasSuffix("_TEXT") || data.category.hasSuffix("_POST") {
            guard let text = String(data: plaintext, encoding: .utf8) else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed Signal UTF-8 message as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": targetMessageID,
                    ],
                )
                return SyncBuildResult(
                    message: makeUnknownMessage(
                        context: context,
                        targetMessageID: targetMessageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try MessageMentionSupport.resolveIncomingMentionsSync(
                content: text,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeContentMessage(
                messageID: targetMessageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                content: text,
                stickerID: nil,
                sharedUserID: nil,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return SyncBuildResult(
                message: message,
                transcriptMessages: [],
                mentions: mentions,
                postCommitSyncs: [],
            )
        }
        
        if data.category.hasSuffix("_IMAGE") || data.category.hasSuffix("_VIDEO") {
            let decodedJSON = String(data: plaintext, encoding: .utf8).flatMap { Data(base64Encoded: $0) }
            guard let decodedJSON,
                  let transfer = try? JSONDecoder.default.decode(TransferAttachmentData.self, from: decodedJSON),
                  let width = transfer.width,
                  let height = transfer.height,
                  width > 0,
                  height > 0
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed Signal image/video payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": targetMessageID,
                    ],
                )
                return SyncBuildResult(
                    message: makeUnknownMessage(
                        context: context,
                        targetMessageID: targetMessageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try MessageMentionSupport.resolveIncomingMentionsSync(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeMediaMessage(
                transfer: transfer,
                messageID: targetMessageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return SyncBuildResult(
                message: message,
                transcriptMessages: [],
                mentions: mentions,
                postCommitSyncs: [],
            )
        }
        
        if data.category.hasSuffix("_DATA") {
            let decodedJSON = String(data: plaintext, encoding: .utf8).flatMap { Data(base64Encoded: $0) }
            guard let decodedJSON,
                  let transfer = try? JSONDecoder.default.decode(TransferAttachmentData.self, from: decodedJSON),
                  transfer.size > 0
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed Signal file payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": targetMessageID,
                    ],
                )
                return SyncBuildResult(
                    message: makeUnknownMessage(
                        context: context,
                        targetMessageID: targetMessageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try MessageMentionSupport.resolveIncomingMentionsSync(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeMediaMessage(
                transfer: transfer,
                messageID: targetMessageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return SyncBuildResult(
                message: message,
                transcriptMessages: [],
                mentions: mentions,
                postCommitSyncs: [],
            )
        }
        
        if data.category.hasSuffix("_AUDIO") {
            let decodedJSON = String(data: plaintext, encoding: .utf8).flatMap { Data(base64Encoded: $0) }
            guard let decodedJSON,
                  let transfer = try? JSONDecoder.default.decode(TransferAttachmentData.self, from: decodedJSON)
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed Signal audio payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": targetMessageID,
                    ],
                )
                return SyncBuildResult(
                    message: makeUnknownMessage(
                        context: context,
                        targetMessageID: targetMessageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try MessageMentionSupport.resolveIncomingMentionsSync(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeMediaMessage(
                transfer: transfer,
                messageID: targetMessageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return SyncBuildResult(
                message: message,
                transcriptMessages: [],
                mentions: mentions,
                postCommitSyncs: [.autoDownloadAudio(targetMessageID)],
            )
        }
        
        if data.category.hasSuffix("_LIVE") {
            let decodedJSON = String(data: plaintext, encoding: .utf8).flatMap { Data(base64Encoded: $0) }
            guard let decodedJSON,
                  let live = try? JSONDecoder.default.decode(TransferLiveData.self, from: decodedJSON)
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed Signal live payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": targetMessageID,
                    ],
                )
                return SyncBuildResult(
                    message: makeUnknownMessage(
                        context: context,
                        targetMessageID: targetMessageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try MessageMentionSupport.resolveIncomingMentionsSync(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeLiveMessage(
                live: live,
                rawContent: String(data: decodedJSON, encoding: .utf8),
                messageID: targetMessageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return SyncBuildResult(
                message: message,
                transcriptMessages: [],
                mentions: mentions,
                postCommitSyncs: [],
            )
        }
        
        if data.category.hasSuffix("_TRANSCRIPT") {
            guard let parsed = try parseTranscriptSync(
                decryptedData: plaintext,
                transcriptID: targetMessageID,
                accountUserID: context.account.userID,
                userStore: userStore,
            ) else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed Signal transcript payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": targetMessageID,
                    ],
                )
                return SyncBuildResult(
                    message: makeUnknownMessage(
                        context: context,
                        targetMessageID: targetMessageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try MessageMentionSupport.resolveIncomingMentionsSync(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeTranscriptParentMessage(
                localContent: parsed.localContent,
                hasAttachment: parsed.hasAttachment,
                messageID: targetMessageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return SyncBuildResult(
                message: message,
                transcriptMessages: parsed.children,
                mentions: mentions,
                postCommitSyncs: parsed.postCommitSyncs,
            )
        }
        
        if data.category.hasSuffix("_STICKER") {
            let decodedJSON = String(data: plaintext, encoding: .utf8).flatMap { Data(base64Encoded: $0) }
            guard let decodedJSON,
                  let stickerData = try? JSONDecoder.default.decode(TransferStickerData.self, from: decodedJSON),
                  !stickerData.stickerID.isEmpty,
                  UUID(uuidString: stickerData.stickerID) != nil
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed Signal sticker payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": targetMessageID,
                    ],
                )
                return SyncBuildResult(
                    message: makeUnknownMessage(
                        context: context,
                        targetMessageID: targetMessageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let stickerExists = try userStore.stickers.stickerExists(id: stickerData.stickerID)
            let message = makeContentMessage(
                messageID: targetMessageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                content: nil,
                stickerID: stickerData.stickerID,
                sharedUserID: nil,
                quoteMessageID: nil,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return SyncBuildResult(
                message: message,
                transcriptMessages: [],
                mentions: nil,
                postCommitSyncs: stickerExists ? [] : [.sticker(stickerData.stickerID)],
            )
        }
        
        if data.category.hasSuffix("_CONTACT") {
            let decodedJSON = String(data: plaintext, encoding: .utf8).flatMap { Data(base64Encoded: $0) }
            guard let decodedJSON,
                  let contactData = try? JSONDecoder.default.decode(TransferContactData.self, from: decodedJSON),
                  !contactData.userID.isEmpty,
                  UUID(uuidString: contactData.userID) != nil
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed Signal contact payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": targetMessageID,
                    ],
                )
                return SyncBuildResult(
                    message: makeUnknownMessage(
                        context: context,
                        targetMessageID: targetMessageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let userExists: Bool
            if contactData.userID == context.account.userID
                || contactData.userID == ConversationSynchronizer.systemUserID
            {
                userExists = true
            } else {
                userExists = try userStore.users.userExists(id: contactData.userID)
            }
            let mentions = try MessageMentionSupport.resolveIncomingMentionsSync(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeContentMessage(
                messageID: targetMessageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                content: nil,
                stickerID: nil,
                sharedUserID: contactData.userID,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return SyncBuildResult(
                message: message,
                transcriptMessages: [],
                mentions: mentions,
                postCommitSyncs: userExists ? [] : [.contactUser(contactData.userID)],
            )
        }
        
        if data.category.hasSuffix("_LOCATION") {
            guard (try? JSONDecoder.default.decode(LocationPayload.self, from: plaintext)) != nil,
                  let content = String(data: plaintext, encoding: .utf8)
            else {
                logger.debug(
                    category: "IncomingContentMessageBuilder",
                    message: "Preserving malformed Signal location payload as UNKNOWN",
                    metadata: [
                        "category": data.category,
                        "messageID": targetMessageID,
                    ],
                )
                return SyncBuildResult(
                    message: makeUnknownMessage(
                        context: context,
                        targetMessageID: targetMessageID,
                        senderID: senderID,
                    ),
                    transcriptMessages: [],
                    mentions: nil,
                    postCommitSyncs: [],
                )
            }
            let mentions = try MessageMentionSupport.resolveIncomingMentionsSync(
                content: nil,
                category: data.category,
                senderID: senderID,
                quoteMessageID: quoteMessageID,
                account: context.account,
                userStore: userStore,
            )
            let message = makeContentMessage(
                messageID: targetMessageID,
                conversationID: data.conversationID,
                senderID: senderID,
                category: data.category,
                content: content,
                stickerID: nil,
                sharedUserID: nil,
                quoteMessageID: quoteMessageID,
                status: context.initialMessageStatus,
                createdAt: data.createdAt,
            )
            return SyncBuildResult(
                message: message,
                transcriptMessages: [],
                mentions: mentions,
                postCommitSyncs: [],
            )
        }
        
        return SyncBuildResult(
            message: makeUnknownMessage(
                context: context,
                targetMessageID: targetMessageID,
                senderID: senderID,
            ),
            transcriptMessages: [],
            mentions: nil,
            postCommitSyncs: [],
        )
    }
    
    static func makeOutcome(
        context: IncomingMessageContext,
        result: AsyncBuildResult,
    ) -> IncomingHandleOutcome {
        let data = context.blazeData
        switch result {
        case .dropped:
            let transaction = IncomingHandleOutcome.emptyTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                historyMessageID: data.messageID,
                ackMessageID: data.messageID,
                ackStatus: .delivered,
            )
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [],
            )
        case let .message(message, transcriptMessages, mentions, postCommitSyncs):
            let transaction = UserStore.IncomingMessageTransaction(
                participantSessionToEnsure: context.participantSessionToEnsure,
                message: message,
                isRedecrypt: false,
                transcriptMessages: transcriptMessages,
                mentionsJSON: mentions?.mentionsJSON,
                mentionsHasRead: mentions?.hasRead ?? false,
                accountUserID: context.account.userID,
                expireIn: data.expireIn,
                historyMessageID: nil,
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
            var actions: [IncomingPostCommitAction] = postCommitSyncs.compactMap { requirement in
                switch requirement {
                case let .backgroundUsers(userIDs):
                    .syncUsers(userIDs)
                case let .backgroundStickers(stickerIDs):
                    .syncStickers(stickerIDs)
                case let .autoDownloadAudio(messageID):
                    .autoDownloadAudio(messageID: messageID)
                case .sticker, .contactUser:
                    nil
                }
            }
            if data.expireIn > 0 {
                actions.append(.checkExpiredMessages)
            }
            return IncomingHandleOutcome(
                transaction: transaction,
                events: [
                    .messageInserted(
                        messageID: data.messageID,
                        conversationID: data.conversationID,
                        origin: context.eventOrigin,
                    ),
                ],
                postCommitActions: actions,
            )
        }
    }
    
    private struct ParsedTranscript: Sendable {
        let localContent: String
        let children: [TranscriptMessage]
        let hasAttachment: Bool
        let postCommitSyncs: [PostCommitSyncRequirement]
    }
    
    private static func parseTranscriptAsync(
        decryptedData: Data,
        transcriptID: String,
        accountUserID: String,
        userStore: UserStore,
    ) async throws -> ParsedTranscript? {
        guard let descendants = try? JSONDecoder.default.decode([TranscriptMessage].self, from: decryptedData) else {
            return nil
        }
        let filtered = descendants.filter { $0.transcriptID == transcriptID }
        guard !filtered.isEmpty else {
            return nil
        }
        var candidateUserIDs: Set<String> = []
        var candidateStickerIDs: Set<String> = []
        for child in filtered {
            if let userID = child.userID, !userID.isEmpty {
                candidateUserIDs.insert(userID)
            }
            if child.category.hasSuffix("_CONTACT"), let sharedUserID = child.sharedUserID, !sharedUserID.isEmpty {
                candidateUserIDs.insert(sharedUserID)
            }
            if child.category.hasSuffix("_STICKER"),
               let stickerID = child.stickerID,
               !stickerID.isEmpty,
               UUID(uuidString: stickerID) != nil
            {
                candidateStickerIDs.insert(stickerID)
            }
        }
        let fullNamesByID = try await userStore.users.fetchFullNames(userIDs: Array(candidateUserIDs))
        var existingStickerIDs: Set<String> = []
        for stickerID in candidateStickerIDs {
            if try await userStore.stickers.stickerExists(id: stickerID) {
                existingStickerIDs.insert(stickerID)
            }
        }
        return finalizeParsedTranscript(
            children: filtered,
            accountUserID: accountUserID,
            fullNamesByID: fullNamesByID,
            existingStickerIDs: existingStickerIDs,
        )
    }
    
    private static func parseTranscriptSync(
        decryptedData: Data,
        transcriptID: String,
        accountUserID: String,
        userStore: UserStore,
    ) throws -> ParsedTranscript? {
        guard let descendants = try? JSONDecoder.default.decode([TranscriptMessage].self, from: decryptedData) else {
            return nil
        }
        let filtered = descendants.filter { $0.transcriptID == transcriptID }
        guard !filtered.isEmpty else {
            return nil
        }
        var candidateUserIDs: Set<String> = []
        var candidateStickerIDs: Set<String> = []
        for child in filtered {
            if let userID = child.userID, !userID.isEmpty {
                candidateUserIDs.insert(userID)
            }
            if child.category.hasSuffix("_CONTACT"), let sharedUserID = child.sharedUserID, !sharedUserID.isEmpty {
                candidateUserIDs.insert(sharedUserID)
            }
            if child.category.hasSuffix("_STICKER"),
               let stickerID = child.stickerID,
               !stickerID.isEmpty,
               UUID(uuidString: stickerID) != nil
            {
                candidateStickerIDs.insert(stickerID)
            }
        }
        let fullNamesByID = try userStore.users.fetchFullNamesSync(userIDs: Array(candidateUserIDs))
        var existingStickerIDs: Set<String> = []
        for stickerID in candidateStickerIDs {
            if try userStore.stickers.stickerExists(id: stickerID) {
                existingStickerIDs.insert(stickerID)
            }
        }
        return finalizeParsedTranscript(
            children: filtered,
            accountUserID: accountUserID,
            fullNamesByID: fullNamesByID,
            existingStickerIDs: existingStickerIDs,
        )
    }
    
    private static func finalizeParsedTranscript(
        children: [TranscriptMessage],
        accountUserID: String,
        fullNamesByID: [String: String],
        existingStickerIDs: Set<String>,
    ) -> ParsedTranscript {
        var hasAttachment = false
        var absentUserIDs: Set<String> = []
        var absentStickerIDs: Set<String> = []
        var normalized: [TranscriptMessage] = []
        normalized.reserveCapacity(children.count)
        
        for var child in children {
            if let userID = child.userID, !userID.isEmpty {
                if let fullName = fullNamesByID[userID] {
                    child.userFullName = fullName
                } else if userID != accountUserID && userID != ConversationSynchronizer.systemUserID {
                    absentUserIDs.insert(userID)
                }
            }
            if MessageCategory.isMediaCategory(child.category) {
                hasAttachment = true
                child.mediaStatus = MediaStatus.pending.rawValue
            } else if child.category.hasSuffix("_STICKER") {
                if let stickerID = child.stickerID,
                   !stickerID.isEmpty,
                   UUID(uuidString: stickerID) != nil
                {
                    if !existingStickerIDs.contains(stickerID) {
                        absentStickerIDs.insert(stickerID)
                    }
                } else {
                    child.stickerID = nil
                }
            } else if child.category.hasSuffix("_CONTACT") {
                if let sharedUserID = child.sharedUserID,
                   !sharedUserID.isEmpty,
                   sharedUserID != accountUserID,
                   sharedUserID != ConversationSynchronizer.systemUserID,
                   fullNamesByID[sharedUserID] == nil
                {
                    absentUserIDs.insert(sharedUserID)
                }
            }
            normalized.append(child)
        }
        
        let localContents = normalized
            .sorted { $0.createdAt < $1.createdAt }
            .map(TranscriptLocalContent.init(transcriptMessage:))
        let localContent: String
        if let encoded = try? JSONEncoder.default.encode(localContents),
           let string = String(data: encoded, encoding: .utf8)
        {
            localContent = string
        } else {
            localContent = ""
        }
        
        var postCommitSyncs: [PostCommitSyncRequirement] = []
        if !absentUserIDs.isEmpty {
            postCommitSyncs.append(.backgroundUsers(Array(absentUserIDs)))
        }
        if !absentStickerIDs.isEmpty {
            postCommitSyncs.append(.backgroundStickers(Array(absentStickerIDs)))
        }
        return ParsedTranscript(
            localContent: localContent,
            children: normalized,
            hasAttachment: hasAttachment,
            postCommitSyncs: postCommitSyncs,
        )
    }
    
    private static func makeMediaMessage(
        transfer: TransferAttachmentData,
        messageID: String,
        conversationID: String,
        senderID: String,
        category: String,
        quoteMessageID: String?,
        status: MessageStatus,
        createdAt: String,
    ) -> Message {
        let extra = AttachmentExtra(
            attachmentID: transfer.attachmentID,
            createdAt: transfer.createdAt ?? "",
            isShareable: transfer.isShareable,
        )
        let content = extra.encodedJSONString()
        return Message(
            messageID: messageID,
            conversationID: conversationID,
            userID: senderID,
            category: category,
            content: content,
            mediaURL: nil,
            mediaMimeType: transfer.mimeType,
            mediaSize: transfer.size,
            mediaDuration: transfer.duration,
            mediaWidth: transfer.width,
            mediaHeight: transfer.height,
            mediaHash: nil,
            mediaKey: transfer.key,
            mediaDigest: transfer.digest,
            mediaStatus: MediaStatus.pending.rawValue,
            mediaWaveform: transfer.waveform,
            thumbImage: transfer.thumbnail,
            thumbURL: nil,
            status: status.rawValue,
            action: nil,
            participantID: nil,
            snapshotID: nil,
            name: transfer.name,
            stickerID: nil,
            sharedUserID: nil,
            quoteMessageID: quoteMessageID,
            quoteContent: nil,
            createdAt: createdAt,
            albumID: nil,
            caption: transfer.caption,
        )
    }
    
    private static func makeLiveMessage(
        live: TransferLiveData,
        rawContent: String?,
        messageID: String,
        conversationID: String,
        senderID: String,
        category: String,
        quoteMessageID: String?,
        status: MessageStatus,
        createdAt: String,
    ) -> Message {
        Message(
            messageID: messageID,
            conversationID: conversationID,
            userID: senderID,
            category: category,
            content: rawContent,
            mediaURL: live.url,
            mediaMimeType: nil,
            mediaSize: nil,
            mediaDuration: nil,
            mediaWidth: live.width,
            mediaHeight: live.height,
            mediaHash: nil,
            mediaKey: nil,
            mediaDigest: nil,
            mediaStatus: nil,
            mediaWaveform: nil,
            thumbImage: nil,
            thumbURL: live.thumbURL,
            status: status.rawValue,
            action: nil,
            participantID: nil,
            snapshotID: nil,
            name: nil,
            stickerID: nil,
            sharedUserID: nil,
            quoteMessageID: quoteMessageID,
            quoteContent: nil,
            createdAt: createdAt,
            albumID: nil,
            caption: nil,
        )
    }
    
    private static func makeTranscriptParentMessage(
        localContent: String,
        hasAttachment: Bool,
        messageID: String,
        conversationID: String,
        senderID: String,
        category: String,
        quoteMessageID: String?,
        status: MessageStatus,
        createdAt: String,
    ) -> Message {
        Message(
            messageID: messageID,
            conversationID: conversationID,
            userID: senderID,
            category: category,
            content: localContent,
            mediaURL: nil,
            mediaMimeType: nil,
            mediaSize: nil,
            mediaDuration: nil,
            mediaWidth: nil,
            mediaHeight: nil,
            mediaHash: nil,
            mediaKey: nil,
            mediaDigest: nil,
            mediaStatus: hasAttachment ? MediaStatus.pending.rawValue : MediaStatus.done.rawValue,
            mediaWaveform: nil,
            thumbImage: nil,
            thumbURL: nil,
            status: status.rawValue,
            action: nil,
            participantID: nil,
            snapshotID: nil,
            name: nil,
            stickerID: nil,
            sharedUserID: nil,
            quoteMessageID: quoteMessageID,
            quoteContent: nil,
            createdAt: createdAt,
            albumID: nil,
            caption: nil,
        )
    }
    
    private static func makeContentMessage(
        messageID: String,
        conversationID: String,
        senderID: String,
        category: String,
        content: String?,
        stickerID: String?,
        sharedUserID: String?,
        quoteMessageID: String?,
        status: MessageStatus,
        createdAt: String,
    ) -> Message {
        Message(
            messageID: messageID,
            conversationID: conversationID,
            userID: senderID,
            category: category,
            content: content,
            mediaURL: nil,
            mediaMimeType: nil,
            mediaSize: nil,
            mediaDuration: nil,
            mediaWidth: nil,
            mediaHeight: nil,
            mediaHash: nil,
            mediaKey: nil,
            mediaDigest: nil,
            mediaStatus: nil,
            mediaWaveform: nil,
            thumbImage: nil,
            thumbURL: nil,
            status: status.rawValue,
            action: nil,
            participantID: nil,
            snapshotID: nil,
            name: nil,
            stickerID: stickerID,
            sharedUserID: sharedUserID,
            quoteMessageID: quoteMessageID,
            quoteContent: nil,
            createdAt: createdAt,
            albumID: nil,
            caption: nil,
        )
    }
    
}
