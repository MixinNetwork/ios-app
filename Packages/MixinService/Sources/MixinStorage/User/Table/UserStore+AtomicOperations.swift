import Foundation
import GRDB
import MixinFoundation

extension UserStore {
    
    package struct IncomingPrecheckResult: Sendable, Equatable {
        
        package let isDuplicate: Bool
        package let hasParticipantSession: Bool
        
        package init(isDuplicate: Bool, hasParticipantSession: Bool) {
            self.isDuplicate = isDuplicate
            self.hasParticipantSession = hasParticipantSession
        }
        
    }
    
    package enum IncomingSystemMutation: Sendable, Equatable {
        case saveParticipant(Participant)
        case saveParticipantSessions([ParticipantSession])
        case removeParticipant(conversationID: String, userID: String)
        case exitGroup(conversationID: String, userID: String)
        case updateParticipantRole(conversationID: String, userID: String, role: String)
        case updateConversationStatus(conversationID: String, status: Int)
        case updateConversationOwner(conversationID: String, ownerID: String)
        case updateConversationExpireIn(conversationID: String, expireIn: Int64)
        case provisionExtensionSession(loginID: String, userID: String, sessionID: String, publicKey: String?, createdAt: String)
        case destroyExtensionSession(loginID: String, userID: String, sessionID: String)
        case saveSnapshot(Snapshot)
        case saveSafeSnapshot(SafeSnapshot, depositHash: String?)
        case saveCircleConversation(circleID: String, conversationID: String, userID: String?, createdAt: String)
        case removeCircleConversation(circleID: String, conversationID: String)
        case deleteCircle(circleID: String)
    }
    
    package struct IncomingMessageMention: Sendable, Equatable {
        
        package let messageID: String
        package let conversationID: String
        package let mentionsJSON: Data
        package let hasRead: Bool
        
        package init(
            messageID: String,
            conversationID: String,
            mentionsJSON: Data,
            hasRead: Bool,
        ) {
            self.messageID = messageID
            self.conversationID = conversationID
            self.mentionsJSON = mentionsJSON
            self.hasRead = hasRead
        }
        
    }
    
    public struct ReadMessageReceipt: Sendable, Equatable {
        
        public let messageID: String
        public let expireAt: Int64?
        
        public init(messageID: String, expireAt: Int64?) {
            self.messageID = messageID
            self.expireAt = expireAt
        }
        
    }
    
    package enum IncomingPinMutation: Sendable, Equatable {
        case pin(conversationID: String, messageIDs: [String], createdAt: String)
        case unpin(conversationID: String, messageIDs: [String])
    }
    
    package struct IncomingMessageTransaction: Sendable, Equatable {
        
        package var participantSessionToEnsure: ParticipantSession?
        package var message: Message?
        package var additionalMessages: [Message]
        package var additionalMentions: [IncomingMessageMention]
        package var isRedecrypt: Bool
        package var transcriptMessages: [TranscriptMessage]
        package var mentionsJSON: Data?
        package var mentionsHasRead: Bool
        package var accountUserID: String?
        package var expireIn: Int64
        package var historyMessageID: String?
        package var recalledMessageID: String?
        package var recalledActorUserID: String?
        package var readMessageIDs: [String]
        package var readExpireAtByMessageID: [String: Int64]
        package var mentionReadMessageIDs: [String]
        package var pinMutation: IncomingPinMutation?
        package var systemMutations: [IncomingSystemMutation]
        package var resendRecords: [ResendSessionMessage]
        package var jobs: [Job]
        
        package init(
            participantSessionToEnsure: ParticipantSession?,
            message: Message?,
            isRedecrypt: Bool,
            transcriptMessages: [TranscriptMessage],
            mentionsJSON: Data?,
            mentionsHasRead: Bool,
            accountUserID: String?,
            expireIn: Int64,
            historyMessageID: String?,
            recalledMessageID: String?,
            recalledActorUserID: String?,
            readMessageIDs: [String],
            readExpireAtByMessageID: [String: Int64],
            mentionReadMessageIDs: [String],
            pinMutation: IncomingPinMutation?,
            systemMutations: [IncomingSystemMutation],
            resendRecords: [ResendSessionMessage],
            jobs: [Job],
        ) {
            self.participantSessionToEnsure = participantSessionToEnsure
            self.message = message
            self.additionalMessages = []
            self.additionalMentions = []
            self.isRedecrypt = isRedecrypt
            self.transcriptMessages = transcriptMessages
            self.mentionsJSON = mentionsJSON
            self.mentionsHasRead = mentionsHasRead
            self.accountUserID = accountUserID
            self.expireIn = expireIn
            self.historyMessageID = historyMessageID
            self.recalledMessageID = recalledMessageID
            self.recalledActorUserID = recalledActorUserID
            self.readMessageIDs = readMessageIDs
            self.readExpireAtByMessageID = readExpireAtByMessageID
            self.mentionReadMessageIDs = mentionReadMessageIDs
            self.pinMutation = pinMutation
            self.systemMutations = systemMutations
            self.resendRecords = resendRecords
            self.jobs = jobs
        }
        
    }
    
    package func precheckIncomingMessage(
        messageID: String,
        conversationID: String,
        userID: String,
        sessionID: String,
        shouldCheckParticipantSession: Bool,
    ) async throws(StorageError) -> IncomingPrecheckResult {
        try await read { db in
            let inMessages = try Int.fetchOne(
                db,
                sql: "SELECT 1 FROM messages WHERE id = ? LIMIT 1",
                arguments: [messageID],
            ) != nil
            let isDuplicate: Bool
            if inMessages {
                isDuplicate = true
            } else {
                isDuplicate = try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM messages_history WHERE message_id = ? LIMIT 1",
                    arguments: [messageID],
                ) != nil
            }
            if isDuplicate || !shouldCheckParticipantSession {
                return IncomingPrecheckResult(
                    isDuplicate: isDuplicate,
                    hasParticipantSession: true,
                )
            }
            let hasSession = try Int.fetchOne(
                db,
                sql: """
                SELECT 1 FROM participant_session
                WHERE conversation_id = ? AND user_id = ? AND session_id = ?
                LIMIT 1
                """,
                arguments: [conversationID, userID, sessionID],
            ) != nil
            return IncomingPrecheckResult(
                isDuplicate: false,
                hasParticipantSession: hasSession,
            )
        }
    }
    
    @discardableResult
    package func applyIncomingMessageTransaction(
        _ transaction: IncomingMessageTransaction,
    ) async throws(StorageError) -> Bool {
        try await write { db in
            try self.applyIncomingMessageTransaction(transaction, in: db)
        }
    }
    
    @discardableResult
    package func applyIncomingMessageTransactionSync(
        _ transaction: IncomingMessageTransaction,
    ) throws(StorageError) -> Bool {
        try writeSync { db in
            try applyIncomingMessageTransaction(transaction, in: db)
        }
    }
    
    private func applyIncomingMessageTransaction(
        _ transaction: IncomingMessageTransaction,
        in db: Database,
    ) throws -> Bool {
            if let session = transaction.participantSessionToEnsure {
                try db.execute(
                    sql: """
                    INSERT OR IGNORE INTO participant_session (
                        conversation_id, user_id, session_id, sent_to_server, created_at, public_key
                    ) VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        session.conversationID,
                        session.userID,
                        session.sessionID,
                        session.sentToServer,
                        session.createdAt,
                        session.publicKey,
                    ],
                )
            }
            
            for mutation in transaction.systemMutations {
                switch mutation {
                case let .saveParticipant(participant):
                    try participant.save(db)
                case let .saveParticipantSessions(sessions):
                    for session in sessions {
                        try session.save(db)
                    }
                case let .removeParticipant(conversationID, userID):
                    try db.execute(
                        sql: "DELETE FROM jobs WHERE action = 'REFRESH_SESSION' AND conversation_id = ? AND user_id = ?",
                        arguments: [conversationID, userID],
                    )
                    try db.execute(
                        sql: "DELETE FROM participants WHERE conversation_id = ? AND user_id = ?",
                        arguments: [conversationID, userID],
                    )
                    try db.execute(
                        sql: "DELETE FROM participant_session WHERE conversation_id = ? AND user_id = ?",
                        arguments: [conversationID, userID],
                    )
                    try db.execute(
                        sql: "UPDATE participant_session SET sent_to_server = NULL WHERE conversation_id = ?",
                        arguments: [conversationID],
                    )
                case let .exitGroup(conversationID, userID):
                    try db.execute(
                        sql: "DELETE FROM jobs WHERE conversation_id = ? AND action IN ('REFRESH_SESSION', 'REFRESH_INCOMING_CONVERSATION')",
                        arguments: [conversationID],
                    )
                    try db.execute(
                        sql: "UPDATE conversations SET unseen_message_count = 0, status = 2 WHERE conversation_id = ?",
                        arguments: [conversationID],
                    )
                    try db.execute(
                        sql: "DELETE FROM participant_session WHERE conversation_id = ?",
                        arguments: [conversationID],
                    )
                    try db.execute(
                        sql: "DELETE FROM participants WHERE conversation_id = ? AND user_id = ?",
                        arguments: [conversationID, userID],
                    )
                case let .updateParticipantRole(conversationID, userID, role):
                    try db.execute(
                        sql: """
                        UPDATE participants
                        SET role = ?
                        WHERE conversation_id = ? AND user_id = ?
                        """,
                        arguments: [role, conversationID, userID],
                    )
                case let .updateConversationStatus(conversationID, status):
                    try db.execute(
                        sql: "UPDATE conversations SET status = ? WHERE conversation_id = ?",
                        arguments: [status, conversationID],
                    )
                case let .updateConversationOwner(conversationID, ownerID):
                    try db.execute(
                        sql: "UPDATE conversations SET owner_id = ? WHERE conversation_id = ?",
                        arguments: [ownerID, conversationID],
                    )
                case let .updateConversationExpireIn(conversationID, expireIn):
                    try db.execute(
                        sql: "UPDATE conversations SET expire_in = ? WHERE conversation_id = ?",
                        arguments: [expireIn, conversationID],
                    )
                case let .provisionExtensionSession(loginID, userID, sessionID, publicKey, createdAt):
                    try recordDesktopSession(loginID: loginID, value: sessionID, lastLogin: createdAt, in: db)
                    try db.execute(
                        sql: """
                        INSERT OR REPLACE INTO participant_session (
                            conversation_id, user_id, session_id, sent_to_server, created_at, public_key
                        )
                        SELECT c.conversation_id, ?, ?, NULL, ?, ?
                        FROM conversations c
                        LEFT JOIN participants p ON p.conversation_id = c.conversation_id
                        WHERE p.user_id = ?
                        """,
                        arguments: [userID, sessionID, createdAt, publicKey, userID],
                    )
                case let .destroyExtensionSession(loginID, userID, sessionID):
                    let lastLogin = userDefaults.account[.lastDesktopLoginDate].map { $0.rfc3339String() }
                    try recordDesktopSession(loginID: loginID, value: "", lastLogin: lastLogin ?? "", in: db)
                    try db.execute(
                        sql: """
                        DELETE FROM jobs
                        WHERE action IN ('SEND_SESSION_MESSAGE', 'SEND_SESSION_MESSAGES')
                        """,
                    )
                    try db.execute(
                        sql: "DELETE FROM participant_session WHERE user_id = ? AND session_id = ?",
                        arguments: [userID, sessionID],
                    )
                case let .saveSnapshot(snapshot):
                    try snapshot.save(db)
                case let .saveSafeSnapshot(snapshot, depositHash):
                    if let depositHash, !depositHash.isEmpty {
                        try db.execute(
                            sql: "DELETE FROM safe_snapshots WHERE type = 'pending' AND deposit LIKE ?",
                            arguments: ["%\(depositHash)%"],
                        )
                    } else if !snapshot.transactionHash.isEmpty {
                        try db.execute(
                            sql: "DELETE FROM safe_snapshots WHERE type = 'pending' AND transaction_hash = ?",
                            arguments: [snapshot.transactionHash],
                        )
                    }
                    try snapshot.insert(db, onConflict: .replace)
                case let .saveCircleConversation(circleID, conversationID, userID, createdAt):
                    try db.execute(
                        sql: """
                        INSERT OR REPLACE INTO circle_conversations (
                            circle_id, conversation_id, user_id, created_at, pin_time
                        ) VALUES (?, ?, ?, ?, NULL)
                        """,
                        arguments: [circleID, conversationID, userID, createdAt],
                    )
                case let .removeCircleConversation(circleID, conversationID):
                    try db.execute(
                        sql: "DELETE FROM circle_conversations WHERE circle_id = ? AND conversation_id = ?",
                        arguments: [circleID, conversationID],
                    )
                case let .deleteCircle(circleID):
                    try db.execute(
                        sql: "DELETE FROM circles WHERE circle_id = ?",
                        arguments: [circleID],
                    )
                    try db.execute(
                        sql: "DELETE FROM circle_conversations WHERE circle_id = ?",
                        arguments: [circleID],
                    )
                }
            }
            
            if let recalledMessageID = transaction.recalledMessageID,
               let recalledConversationID = try String.fetchOne(
                   db,
                   sql: "SELECT conversation_id FROM messages WHERE id = ? LIMIT 1",
                   arguments: [recalledMessageID],
               )
            {
                try db.execute(
                    sql: """
                    UPDATE messages
                    SET category = 'MESSAGE_RECALL',
                        participant_id = COALESCE(?, participant_id),
                        status = CASE WHEN status = 'FAILED' THEN 'DELIVERED' ELSE status END,
                        content = NULL,
                        media_url = NULL,
                        media_mime_type = NULL,
                        media_size = NULL,
                        media_duration = NULL,
                        media_width = NULL,
                        media_height = NULL,
                        media_hash = NULL,
                        media_key = NULL,
                        media_digest = NULL,
                        media_status = NULL,
                        media_waveform = NULL,
                        thumb_image = NULL,
                        thumb_url = NULL,
                        name = NULL,
                        sticker_id = NULL,
                        shared_user_id = NULL,
                        quote_message_id = NULL,
                        quote_content = NULL,
                        caption = NULL
                    WHERE id = ?
                    """,
                    arguments: [transaction.recalledActorUserID, recalledMessageID],
                )
                try Self.cleanUpRecalledMessage(
                    messageID: recalledMessageID,
                    conversationID: recalledConversationID,
                    in: db,
                )
                if let accountUserID = transaction.accountUserID {
                    try Self.refreshUnseenMessageCount(
                        conversationID: recalledConversationID,
                        accountUserID: accountUserID,
                        in: db,
                    )
                }
            }
            
            if !transaction.readMessageIDs.isEmpty {
                let placeholders = Array(repeating: "?", count: transaction.readMessageIDs.count)
                    .joined(separator: ", ")
                let eligibleRows = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT id, conversation_id
                    FROM messages
                    WHERE id IN (\(placeholders)) AND status NOT IN ('FAILED', 'READ')
                    """,
                    arguments: StatementArguments(transaction.readMessageIDs),
                )
                let eligibleIDs = eligibleRows.compactMap { $0["id"] as String? }
                if !eligibleIDs.isEmpty {
                    let eligiblePlaceholders = Array(repeating: "?", count: eligibleIDs.count)
                        .joined(separator: ", ")
                    try db.execute(
                        sql: "UPDATE messages SET status = 'READ' WHERE id IN (\(eligiblePlaceholders))",
                        arguments: StatementArguments(eligibleIDs),
                    )
                    if let accountUserID = transaction.accountUserID {
                        let affectedConversationIDs = Set(eligibleRows.compactMap { $0["conversation_id"] as String? })
                        for conversationID in affectedConversationIDs {
                            try Self.refreshUnseenMessageCount(
                                conversationID: conversationID,
                                accountUserID: accountUserID,
                                in: db,
                            )
                        }
                    }
                }
                let fallbackNow = Int64(Date().timeIntervalSince1970)
                for messageID in transaction.readMessageIDs {
                    if let expireAt = transaction.readExpireAtByMessageID[messageID] {
                        try db.execute(
                            sql: "UPDATE expired_messages SET expire_at = ? WHERE message_id = ? AND expire_at IS NULL",
                            arguments: [expireAt, messageID],
                        )
                    } else {
                        try db.execute(
                            sql: """
                            UPDATE expired_messages
                            SET expire_at = CAST(? + expire_in AS INTEGER)
                            WHERE message_id = ? AND expire_at IS NULL
                            """,
                            arguments: [fallbackNow, messageID],
                        )
                    }
                }
            }
            
            if !transaction.mentionReadMessageIDs.isEmpty {
                let placeholders = Array(repeating: "?", count: transaction.mentionReadMessageIDs.count)
                    .joined(separator: ", ")
                try db.execute(
                    sql: "UPDATE message_mentions SET has_read = 1 WHERE message_id IN (\(placeholders))",
                    arguments: StatementArguments(transaction.mentionReadMessageIDs),
                )
            }
            
            if let pinMutation = transaction.pinMutation {
                switch pinMutation {
                case let .pin(conversationID, messageIDs, createdAt):
                    for messageID in messageIDs {
                        try db.execute(
                            sql: """
                            INSERT OR REPLACE INTO pin_messages (message_id, conversation_id, created_at)
                            VALUES (?, ?, ?)
                            """,
                            arguments: [messageID, conversationID, createdAt],
                        )
                    }
                case let .unpin(conversationID, messageIDs):
                    if !messageIDs.isEmpty {
                        let placeholders = Array(repeating: "?", count: messageIDs.count)
                            .joined(separator: ", ")
                        var arguments: [any DatabaseValueConvertible] = [conversationID]
                        arguments.append(contentsOf: messageIDs)
                        try db.execute(
                            sql: """
                            DELETE FROM pin_messages
                            WHERE conversation_id = ? AND message_id IN (\(placeholders))
                            """,
                            arguments: StatementArguments(arguments),
                        )
                    }
                }
            }
            
            var didSavePrimaryMessage = false
            if var message = transaction.message {
                let shouldSkipRedecrypt: Bool
                if transaction.isRedecrypt {
                    if let existing = try Row.fetchOne(
                        db,
                        sql: """
                        SELECT m.conversation_id, m.user_id, m.category, m.status, m.created_at,
                               m.quote_message_id
                        FROM messages m
                        WHERE m.id = ?
                        LIMIT 1
                        """,
                        arguments: [message.messageID],
                    ),
                        let existingConversationID: String = existing["conversation_id"],
                        let existingUserID: String = existing["user_id"],
                        let existingCategory: String = existing["category"],
                        let existingStatus: String = existing["status"],
                        let existingCreatedAt: String = existing["created_at"],
                        existingConversationID == message.conversationID,
                        existingUserID == message.userID,
                        existingCategory == message.category,
                        existingStatus == "FAILED"
                    {
                        message.createdAt = existingCreatedAt
                        if message.quoteMessageID == nil {
                            message.quoteMessageID = existing["quote_message_id"]
                        }
                        shouldSkipRedecrypt = false
                    } else {
                        shouldSkipRedecrypt = true
                    }
                } else {
                    shouldSkipRedecrypt = false
                }
                let original = message
                if !shouldSkipRedecrypt {
                    try Messages.mergePendingStatus(into: &message, in: db)
                }
                let isExpiredOnArrival = !transaction.isRedecrypt
                    && transaction.expireIn > 0
                    && message.userID == transaction.accountUserID
                    && Int64(Date().timeIntervalSince(Self.creationDate(of: message))) >= transaction.expireIn
                if isExpiredOnArrival {
                    try MessageHistory(messageID: message.messageID).save(db)
                }
                if !shouldSkipRedecrypt && !isExpiredOnArrival {
                    if message.quoteContent == nil,
                       message.category != "MESSAGE_PIN",
                       let quoteID = message.quoteMessageID,
                       !quoteID.isEmpty
                    {
                        message.quoteContent = try Self.buildQuoteContent(for: quoteID, in: db)
                    }
                    try message.save(db)
                    didSavePrimaryMessage = true
                    if transaction.isRedecrypt {
                        // Older versions saved my undecryptable messages without a countdown.
                        if message.userID == transaction.accountUserID {
                            try db.execute(
                                sql: """
                                UPDATE expired_messages
                                SET expire_at = CAST(? + expire_in AS INTEGER)
                                WHERE message_id = ? AND expire_at IS NULL
                                """,
                                arguments: [
                                    Int64(Self.creationDate(of: message).timeIntervalSince1970),
                                    message.messageID,
                                ],
                            )
                        }
                    } else {
                        // A delivery receipt that came first must not hold back the countdown of a sent message.
                        try Self.saveExpiredMessage(
                            for: message.status == "READ" ? message : original,
                            accountUserID: transaction.accountUserID,
                            expireIn: transaction.expireIn,
                            in: db,
                        )
                    }
                    for transcript in transaction.transcriptMessages {
                        try transcript.save(db)
                    }
                    if let mentionsJSON = transaction.mentionsJSON {
                        try db.execute(
                            sql: """
                            INSERT OR REPLACE INTO message_mentions (
                                message_id, conversation_id, mentions, has_read
                            ) VALUES (?, ?, ?, ?)
                            """,
                            arguments: [
                                message.messageID,
                                message.conversationID,
                                mentionsJSON,
                                transaction.mentionsHasRead ? 1 : 0,
                            ],
                        )
                    }
                    try Self.updateConversationOnInsertMessage(
                        message: message,
                        accountUserID: transaction.accountUserID,
                        in: db,
                    )
                    if userDefaults.database[.isFTSInitialized] {
                        try Self.insertFTSContentIfNeeded(
                            message: message,
                            transcriptMessages: transaction.transcriptMessages,
                            in: db,
                        )
                    }
                    if transaction.isRedecrypt,
                       let quoteContent = try Self.buildQuoteContent(for: message.messageID, in: db)
                    {
                        try db.execute(
                            sql: """
                            UPDATE messages
                            SET quote_content = ?
                            WHERE conversation_id = ? AND quote_message_id = ?
                            """,
                            arguments: [quoteContent, message.conversationID, message.messageID],
                        )
                    }
                }
            }
            for var extra in transaction.additionalMessages {
                try Messages.mergePendingStatus(into: &extra, in: db)
                try extra.save(db)
                try Self.updateConversationOnInsertMessage(
                    message: extra,
                    accountUserID: transaction.accountUserID,
                    in: db,
                )
            }
            for mention in transaction.additionalMentions {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO message_mentions (
                        message_id, conversation_id, mentions, has_read
                    ) VALUES (?, ?, ?, ?)
                    """,
                    arguments: [
                        mention.messageID,
                        mention.conversationID,
                        mention.mentionsJSON,
                        mention.hasRead ? 1 : 0,
                    ],
                )
            }
            if let historyMessageID = transaction.historyMessageID {
                try MessageHistory(messageID: historyMessageID).save(db)
                try db.execute(
                    sql: "DELETE FROM properties WHERE key = ?",
                    arguments: [Messages.receiptKey(historyMessageID)],
                )
            }
            for record in transaction.resendRecords {
                try record.save(db)
            }
            for job in transaction.jobs {
                try Self.insertJobIfAbsent(job, in: db)
            }
            return didSavePrimaryMessage
    }
    
    // Commit the preference projection with history and ACK. Reapply it before workers start
    // if a process died between the SQLite commit and the UserDefaults write.
    private func recordDesktopSession(loginID: String, value: String, lastLogin: String, in db: Database) throws {
        let record = Property(key: Property.desktopSessionKey(loginID: loginID), value: value, updatedAt: lastLogin)
        try record.save(db)
        db.afterNextTransaction { [self] _ in
            applyDesktopSessionPreferences(record)
        }
    }
    
    package func restoreDesktopSession(loginID: String) throws(StorageError) {
        if let record = try readSync({ db in try Property.fetchOne(db, key: Property.desktopSessionKey(loginID: loginID)) }) {
            applyDesktopSessionPreferences(record)
        }
    }
    
    private func applyDesktopSessionPreferences(_ record: Property) {
        if let lastLogin = Date(rfc3339: record.updatedAt) {
            userDefaults.account[.lastDesktopLoginDate] = lastLogin
        }
        userDefaults.account[.extensionSession] = record.value.isEmpty ? nil : record.value
    }
    
    @discardableResult
    package func completeOutgoingMessageJob(
        jobID: String,
        messageID: String?,
        status: String,
    ) async throws(StorageError) -> Bool {
        try await write { db in
            try db.execute(
                sql: "DELETE FROM jobs WHERE job_id = ?",
                arguments: [jobID],
            )
            guard let messageID, !messageID.isEmpty else {
                return false
            }
            guard let currentStatus = try String.fetchOne(
                db,
                sql: "SELECT status FROM messages WHERE id = ? LIMIT 1",
                arguments: [messageID],
            ) else {
                return false
            }
            // Start the countdown even if a receipt has already moved the status past SENT.
            if status == "SENT", currentStatus != "FAILED" {
                let now = Int64(Date().timeIntervalSince1970)
                try db.execute(
                    sql: """
                    UPDATE expired_messages
                    SET expire_at = CAST(? + expire_in AS INTEGER)
                    WHERE message_id = ? AND expire_at IS NULL
                    """,
                    arguments: [now, messageID],
                )
            }
            guard currentStatus != "FAILED",
                  Messages.statusOrder(status) > Messages.statusOrder(currentStatus)
            else {
                return false
            }
            try db.execute(
                sql: "UPDATE messages SET status = ? WHERE id = ?",
                arguments: [status, messageID],
            )
            return true
        }
    }
    
    package enum ConversationSyncCondition: Sendable {
        case unconditional
        case refresh(requiresPendingJob: Bool)
        case create
    }
    
    package func applyConversationSync(
        conversation: Conversation,
        participants: [Participant],
        participantSessions: [ParticipantSession]?,
    ) async throws(StorageError) {
        _ = try await applyConversationSync(
            conversation: conversation,
            participants: participants,
            participantSessions: participantSessions,
            condition: .unconditional,
        )
    }
    
    package func applyConversationSync(
        conversation: Conversation,
        participants: [Participant],
        participantSessions: [ParticipantSession]?,
        condition: ConversationSyncCondition,
    ) async throws(StorageError) -> Conversation? {
        try await write { [self] db in
            let requiresPendingJob: Bool
            switch condition {
            case .unconditional:
                requiresPendingJob = false
            case let .refresh(pending):
                requiresPendingJob = pending
            case .create:
                requiresPendingJob = false
                guard try Int.fetchOne(
                    db,
                    sql: "SELECT status FROM conversations WHERE conversation_id = ?",
                    arguments: [conversation.conversationID],
                ) == 0 else {
                    return nil
                }
            }
            let jobID = Jobs.IncomingSync.conversation.jobID(for: conversation.conversationID)
            try db.execute(sql: "DELETE FROM jobs WHERE job_id = ?", arguments: [jobID])
            if requiresPendingJob && db.changesCount == 0 {
                return nil
            }
            if let existing = try Conversation.fetchOne(db, key: conversation.conversationID) {
                var iconURL = conversation.iconURL
                if conversation.category == "GROUP" {
                    if let oldIcon = existing.iconURL, !oldIcon.isEmpty, URL(string: oldIcon)?.scheme == nil {
                        if (iconURL ?? "").isEmpty {
                            iconURL = oldIcon
                        } else if oldIcon != iconURL, oldIcon == (oldIcon as NSString).lastPathComponent,
                                  oldIcon != ".", oldIcon != "..", !oldIcon.utf8.contains(0),
                                  try Int.fetchOne(
                                      db,
                                      sql: """
                                      SELECT 1 FROM conversations
                                      WHERE conversation_id != ? AND icon_url = ? COLLATE NOCASE LIMIT 1
                                      """,
                                      arguments: [conversation.conversationID, oldIcon],
                                  ) == nil {
                            let file = groupIconsURL.appendingPathComponent(oldIcon)
                            db.afterNextTransaction { _ in
                                if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                                    try? FileManager.default.removeItem(at: file)
                                }
                            }
                        }
                    }
                    if let announcement = conversation.announcement, !announcement.isEmpty,
                       announcement != existing.announcement {
                        db.afterNextTransaction { [self] _ in
                            userDefaults.user[.hasUnreadAnnouncement][conversation.conversationID] = true
                        }
                    }
                }
                try db.execute(
                    sql: """
                    UPDATE conversations
                    SET owner_id = ?,
                        category = ?,
                        name = ?,
                        icon_url = ?,
                        announcement = ?,
                        status = ?,
                        mute_until = ?,
                        code_url = ?,
                        expire_in = ?,
                        created_at = ?
                    WHERE conversation_id = ?
                    """,
                    arguments: [
                        conversation.ownerID,
                        conversation.category,
                        conversation.name,
                        iconURL,
                        conversation.announcement,
                        conversation.status,
                        conversation.muteUntil,
                        conversation.codeURL,
                        conversation.expireIn,
                        conversation.createdAt,
                        conversation.conversationID,
                    ],
                )
            } else if requiresPendingJob {
                return nil
            } else {
                try conversation.insert(db)
            }
            // FIXME: A refresh response can contain a participant list from before a membership event committed.
            // Replacing the list here can restore a removed participant or discard a newly added one.
            try db.execute(
                sql: "DELETE FROM participants WHERE conversation_id = ?",
                arguments: [conversation.conversationID],
            )
            for participant in participants {
                try participant.save(db)
            }
            try db.execute(
                sql: """
                UPDATE participants SET status = 1 WHERE conversation_id = ?
                    AND user_id IN (SELECT user_id FROM users)
                """,
                arguments: [conversation.conversationID],
            )
            if let participantSessions {
                let existingRows = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT user_id, session_id, sent_to_server
                    FROM participant_session
                    WHERE conversation_id = ? AND sent_to_server = 1
                    """,
                    arguments: [conversation.conversationID],
                )
                var sentToServerByKey: [String: Int?] = [:]
                for row in existingRows {
                    if let userID: String = row["user_id"], let sessionID: String = row["session_id"] {
                        let sentToServer: Int? = row["sent_to_server"]
                        sentToServerByKey["\(userID):\(sessionID)"] = sentToServer
                    }
                }
                try db.execute(
                    sql: "DELETE FROM participant_session WHERE conversation_id = ?",
                    arguments: [conversation.conversationID],
                )
                for session in participantSessions {
                    var preserved = session
                    let key = "\(session.userID):\(session.sessionID)"
                    if let existing = sentToServerByKey[key] {
                        preserved.sentToServer = existing
                    }
                    try preserved.save(db)
                }
            }
            return try Conversation.fetchOne(db, key: conversation.conversationID)
        }
    }
    
    package func updateOutgoingRoute(
        jobID: String,
        messageID: String,
        expectedCategories: [String],
        category: String,
        blazeMessage: Data,
    ) async throws(StorageError) -> Bool {
        guard !expectedCategories.isEmpty else {
            return false
        }
        return try await write { db in
            guard try Job.exists(db, key: ["job_id": jobID]) else {
                return false
            }
            let placeholders = Array(repeating: "?", count: expectedCategories.count).joined(separator: ", ")
            var arguments: [any DatabaseValueConvertible] = [category, messageID]
            arguments.append(contentsOf: expectedCategories)
            try db.execute(
                sql: "UPDATE messages SET category = ? WHERE id = ? AND category IN (\(placeholders))",
                arguments: StatementArguments(arguments),
            )
            guard db.changesCount == 1 else {
                return false
            }
            try db.execute(
                sql: "UPDATE jobs SET blaze_message = ? WHERE job_id = ?",
                arguments: [blazeMessage, jobID],
            )
            return true
        }
    }
    
    package func completeParticipantSessionRefresh(
        job: Job,
        conversationID: String,
        userID: String,
        sessions: [ParticipantSession],
    ) async throws(StorageError) -> Bool {
        try await write { db in
            try db.execute(
                sql: "DELETE FROM jobs WHERE orderId = ? AND job_id = ?",
                arguments: [job.orderID, job.jobID],
            )
            guard db.changesCount == 1 else {
                return false
            }
            let isMember = try Bool.fetchOne(
                db,
                sql: """
                SELECT EXISTS (
                    SELECT 1 FROM participants p JOIN conversations c USING (conversation_id)
                    WHERE p.conversation_id = ? AND p.user_id = ? AND c.status != 2
                )
                """,
                arguments: [conversationID, userID],
            )
            guard isMember == true else {
                return false
            }
            for session in sessions where session.userID == userID && session.conversationID == conversationID {
                try session.save(db)
            }
            return true
        }
    }
    
    package func saveOutgoingMessageAndJob(
        message: Message,
        job: Job,
    ) async throws(StorageError) {
        try await saveOutgoingMessageAndJob(
            message: message,
            mentionsJSON: nil,
            expireIn: 0,
            job: job,
        )
    }
    
    package func saveOutgoingMessageAndJob(
        message: Message,
        mentionsJSON: Data?,
        expireIn: Int64,
        job: Job,
    ) async throws(StorageError) {
        _ = try await insertOutgoingMessageAndJobIfAbsent(
            message: message,
            transcriptMessages: [],
            mentionsJSON: mentionsJSON,
            expireIn: expireIn,
            newContactOwnerID: nil,
            makeJob: { _ in job },
        )
    }
    
    package func insertOutgoingMessageAndJobIfAbsent(
        message: Message,
        transcriptMessages: [TranscriptMessage],
        mentionsJSON: Data?,
        expireIn: Int64,
        newContactOwnerID: String?,
        makeJob: @escaping @Sendable (Int64) throws -> Job,
    ) async throws(StorageError) -> (message: Message, inserted: Bool) {
        try await write { [self] db in
            if let existing = try Message.fetchOne(db, key: message.messageID) {
                return (existing, false)
            }
            if let recipientID = newContactOwnerID, !recipientID.isEmpty {
                try db.execute(
                    sql: """
                    INSERT OR IGNORE INTO conversations
                        (conversation_id, owner_id, category, status, created_at, unseen_message_count)
                    VALUES (?, ?, 'CONTACT', 0, ?, 0)
                    """,
                    arguments: [message.conversationID, recipientID, message.createdAt],
                )
            }
            var outgoing = message
            if outgoing.quoteContent == nil,
               let quoteID = outgoing.quoteMessageID,
               !quoteID.isEmpty
            {
                outgoing.quoteContent = try Self.buildQuoteContent(for: quoteID, in: db)
            }
            try Messages.mergePendingStatus(into: &outgoing, in: db)
            try outgoing.save(db)
            for child in transcriptMessages {
                try child.save(db)
            }
            if let mentionsJSON {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO message_mentions (
                        message_id, conversation_id, mentions, has_read
                    ) VALUES (?, ?, ?, 1)
                    """,
                    arguments: [outgoing.messageID, outgoing.conversationID, mentionsJSON],
                )
            }
            // A pending contact gets its authoritative duration in the creation response.
            let pendingContact = try Bool.fetchOne(
                db,
                sql: "SELECT status = 0 AND category = 'CONTACT' FROM conversations WHERE conversation_id = ?",
                arguments: [outgoing.conversationID],
            ) ?? false
            if !pendingContact {
                // The countdown starts when the server confirms the message.
                try Self.saveExpiredMessage(
                    for: outgoing,
                    accountUserID: nil,
                    expireIn: expireIn,
                    in: db,
                )
            }
            try Self.updateConversationOnInsertMessage(
                message: outgoing,
                accountUserID: nil,
                in: db,
            )
            if userDefaults.database[.isFTSInitialized] {
                let transcriptChildren: [TranscriptMessage]
                if !transcriptMessages.isEmpty {
                    transcriptChildren = transcriptMessages
                } else if outgoing.category.hasSuffix("_TRANSCRIPT") {
                    transcriptChildren = try TranscriptMessage.fetchAll(
                        db,
                        sql: "SELECT * FROM transcript_messages WHERE transcript_id = ? ORDER BY created_at ASC",
                        arguments: [outgoing.messageID],
                    )
                } else {
                    transcriptChildren = []
                }
                try Self.insertFTSContentIfNeeded(
                    message: outgoing,
                    transcriptMessages: transcriptChildren,
                    in: db,
                )
            }
            let job = try makeJob(pendingContact ? 0 : expireIn)
            try Self.insertJobIfAbsent(job, in: db)
            return (outgoing, true)
        }
    }
    
    package func retryAttachmentUpload(
        message: Message,
        job: Job,
    ) async throws(StorageError) -> (jobID: String, statusChanged: Bool)? {
        try await write { db in
            guard let mediaStatus = try String.fetchOne(
                db,
                sql: """
                SELECT media_status FROM messages
                WHERE id = ? AND user_id = ? AND category = ? AND status = 'SENDING'
                """,
                arguments: [message.messageID, message.userID, message.category],
            ), mediaStatus == "PENDING" || mediaStatus == "CANCELED" else {
                return nil
            }
            let existingID = try String.fetchOne(
                db,
                sql: "SELECT job_id FROM jobs WHERE message_id = ? AND action = ? ORDER BY orderId LIMIT 1",
                arguments: [message.messageID, job.action],
            )
            if existingID == nil {
                try Self.insertJobIfAbsent(job, in: db)
            }
            if mediaStatus != "PENDING" {
                try db.execute(
                    sql: "UPDATE messages SET media_status = 'PENDING' WHERE id = ?",
                    arguments: [message.messageID],
                )
            }
            return (existingID ?? job.jobID, mediaStatus != "PENDING")
        }
    }
    
    package func cancelAttachmentTransfer(
        messageID: String,
        uploadJobID: String?,
    ) async throws(StorageError) -> Message? {
        try await write { db in
            if let uploadJobID {
                try db.execute(
                    sql: "DELETE FROM jobs WHERE job_id = ? AND message_id = ?",
                    arguments: [uploadJobID, messageID],
                )
                guard db.changesCount > 0 else {
                    return nil
                }
            } else {
                try db.execute(
                    sql: """
                    DELETE FROM jobs WHERE message_id = ?
                      AND action IN ('UPLOAD_ATTACHMENT', 'UPLOAD_TRANSCRIPT_ATTACHMENT', 'RECOVER_ATTACHMENT')
                    """,
                    arguments: [messageID],
                )
            }
            try db.execute(
                sql: """
                UPDATE messages SET media_status = 'CANCELED'
                WHERE id = ? AND category != 'MESSAGE_RECALL'
                  AND COALESCE(media_status, '') NOT IN ('DONE', 'READ', 'CANCELED')
                """,
                arguments: [messageID],
            )
            guard db.changesCount > 0 else {
                return nil
            }
            return try Message.fetchOne(db, key: messageID)
        }
    }
    
    @discardableResult
    package func saveUploadedAttachmentAndEnqueueSendJob(
        messageID: String,
        content: String,
        mediaKey: Data?,
        mediaDigest: Data?,
        mediaStatus: String,
        sendJob: Job,
    ) async throws(StorageError) -> Bool {
        try await saveUploadedAttachmentAndEnqueueSendJob(
            messageID: messageID,
            content: content,
            mediaKey: mediaKey,
            mediaDigest: mediaDigest,
            mediaStatus: mediaStatus,
            sendJob: sendJob,
            uploadJobIDToDelete: nil,
        )
    }
    
    @discardableResult
    package func saveUploadedAttachmentAndEnqueueSendJob(
        messageID: String,
        content: String,
        mediaKey: Data?,
        mediaDigest: Data?,
        mediaStatus: String,
        sendJob: Job,
        uploadJobIDToDelete: String?,
    ) async throws(StorageError) -> Bool {
        try await write { db in
            if let uploadJobIDToDelete {
                try db.execute(
                    sql: "DELETE FROM jobs WHERE job_id = ?",
                    arguments: [uploadJobIDToDelete],
                )
                guard db.changesCount > 0 else {
                    return false
                }
            }
            try db.execute(
                sql: """
                UPDATE messages
                SET content = ?, media_key = ?, media_digest = ?, media_status = ?
                WHERE id = ? AND category != 'MESSAGE_RECALL'
                """,
                arguments: [content, mediaKey, mediaDigest, mediaStatus, messageID],
            )
            guard db.changesCount > 0 else {
                return false
            }
            try Self.insertJobIfAbsent(sendJob, in: db)
            return true
        }
    }
    
    @discardableResult
    package func saveUploadedTranscriptAndEnqueueSendJob(
        messageID: String,
        mediaStatus: String,
        sendJob: Job,
    ) async throws(StorageError) -> Bool {
        try await saveUploadedTranscriptAndEnqueueSendJob(
            messageID: messageID,
            mediaStatus: mediaStatus,
            sendJob: sendJob,
            uploadJobIDToDelete: nil,
        )
    }
    
    @discardableResult
    package func saveUploadedTranscriptAndEnqueueSendJob(
        messageID: String,
        mediaStatus: String,
        sendJob: Job,
        uploadJobIDToDelete: String?,
    ) async throws(StorageError) -> Bool {
        try await write { db in
            if let uploadJobIDToDelete {
                try db.execute(
                    sql: "DELETE FROM jobs WHERE job_id = ?",
                    arguments: [uploadJobIDToDelete],
                )
                guard db.changesCount > 0 else {
                    return false
                }
            }
            try db.execute(
                sql: """
                UPDATE messages
                SET media_status = ?
                WHERE id = ? AND category != 'MESSAGE_RECALL'
                """,
                arguments: [mediaStatus, messageID],
            )
            guard db.changesCount > 0 else {
                return false
            }
            try Self.insertJobIfAbsent(sendJob, in: db)
            return true
        }
    }
    
    package func replaceUploadJobWithSendJob(
        uploadJobID: String?,
        sendJob: Job,
    ) async throws(StorageError) {
        try await write { db in
            try Self.insertJobIfAbsent(sendJob, in: db)
            if let uploadJobID {
                try db.execute(
                    sql: "DELETE FROM jobs WHERE job_id = ?",
                    arguments: [uploadJobID],
                )
            }
        }
    }
    
    package func markConversationMessagesRead(
        conversationID: String,
        accountUserID: String,
        limit: Int,
        makeJobs: @Sendable ([ReadMessageReceipt]) throws -> [Job],
    ) async throws(StorageError) -> [ReadMessageReceipt] {
        try await write { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT m.id, em.expire_in, em.expire_at
                FROM (
                    SELECT rowid AS message_rowid
                    FROM messages INDEXED BY index_messages_pick
                    WHERE conversation_id = ? AND status = 'DELIVERED' AND user_id != ?
                    ORDER BY created_at ASC, rowid ASC
                    LIMIT ?
                ) unread
                INNER JOIN messages m ON m.rowid = unread.message_rowid
                LEFT JOIN expired_messages em ON m.id = em.message_id
                ORDER BY m.created_at ASC, m.rowid ASC
                """,
                arguments: [conversationID, accountUserID, limit],
            )
            guard !rows.isEmpty else {
                return []
            }
            let now = Int64(Date().timeIntervalSince1970)
            var messageIDs: [String] = []
            var receipts: [ReadMessageReceipt] = []
            for row in rows {
                guard let messageID: String = row["id"] else {
                    continue
                }
                messageIDs.append(messageID)
                let expireIn: Int64? = row["expire_in"]
                let existingExpireAt: Int64? = row["expire_at"]
                let resolvedExpireAt: Int64?
                if let existingExpireAt {
                    resolvedExpireAt = existingExpireAt
                } else if let expireIn, expireIn > 0 {
                    resolvedExpireAt = Self.expirationTimestamp(start: now, duration: expireIn)
                } else {
                    resolvedExpireAt = nil
                }
                receipts.append(ReadMessageReceipt(messageID: messageID, expireAt: resolvedExpireAt))
            }
            guard !messageIDs.isEmpty else {
                return []
            }
            let placeholders = Array(repeating: "?", count: messageIDs.count).joined(separator: ", ")
            try db.execute(
                sql: "UPDATE messages SET status = 'READ' WHERE id IN (\(placeholders))",
                arguments: StatementArguments(messageIDs),
            )
            for receipt in receipts {
                if let expireAt = receipt.expireAt {
                    try db.execute(
                        sql: """
                        UPDATE expired_messages
                        SET expire_at = ?
                        WHERE message_id = ? AND expire_at IS NULL
                        """,
                        arguments: [expireAt, receipt.messageID],
                    )
                }
            }
            if let lastReadID = messageIDs.last {
                try db.execute(
                    sql: "UPDATE conversations SET last_read_message_id = ? WHERE conversation_id = ?",
                    arguments: [lastReadID, conversationID],
                )
            }
            try Self.refreshUnseenMessageCount(
                conversationID: conversationID,
                accountUserID: accountUserID,
                in: db,
            )
            let jobs = try makeJobs(receipts)
            for job in jobs {
                try Self.insertJobIfAbsent(job, in: db)
            }
            return receipts
        }
    }
    
    @discardableResult
    package func markMentionRead(
        messageID: String,
        extensionSessionJob: Job?,
    ) async throws(StorageError) -> Bool {
        try await write { db in
            try db.execute(
                sql: "UPDATE message_mentions SET has_read = 1 WHERE message_id = ? AND has_read = 0",
                arguments: [messageID],
            )
            guard db.changesCount > 0 else {
                return false
            }
            if let extensionSessionJob {
                try Self.insertJobIfAbsent(extensionSessionJob, in: db)
            }
            return true
        }
    }
    
    package func applyOutgoingPinMessages(
        pinMutation: IncomingPinMutation,
        noticeMessages: [Message],
        noticeMentions: [IncomingMessageMention],
        pinJob: Job,
    ) async throws(StorageError) {
        try await write { db in
            switch pinMutation {
            case let .pin(conversationID, messageIDs, createdAt):
                for messageID in messageIDs {
                    try db.execute(
                        sql: """
                        INSERT OR REPLACE INTO pin_messages (message_id, conversation_id, created_at)
                        VALUES (?, ?, ?)
                        """,
                        arguments: [messageID, conversationID, createdAt],
                    )
                }
            case let .unpin(conversationID, messageIDs):
                if !messageIDs.isEmpty {
                    let placeholders = Array(repeating: "?", count: messageIDs.count).joined(separator: ", ")
                    var arguments: [any DatabaseValueConvertible] = [conversationID]
                    arguments.append(contentsOf: messageIDs)
                    try db.execute(
                        sql: """
                        DELETE FROM pin_messages
                        WHERE conversation_id = ? AND message_id IN (\(placeholders))
                        """,
                        arguments: StatementArguments(arguments),
                    )
                }
            }
            for notice in noticeMessages {
                try notice.save(db)
                try Self.updateConversationOnInsertMessage(
                    message: notice,
                    accountUserID: nil,
                    in: db,
                )
            }
            for mention in noticeMentions {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO message_mentions (
                        message_id, conversation_id, mentions, has_read
                    ) VALUES (?, ?, ?, ?)
                    """,
                    arguments: [
                        mention.messageID,
                        mention.conversationID,
                        mention.mentionsJSON,
                        mention.hasRead ? 1 : 0,
                    ],
                )
            }
            try Self.insertJobIfAbsent(pinJob, in: db)
        }
    }
    
    package enum PendingCallJobResolution: Sendable, Equatable {
        case insertedMissedCall
        case skippedExistingMessage
        case readyForDelivery
    }
    
    package func completePendingWebRTCJob(
        jobID: String,
        checkExistingMessageID: String?,
        missedCallMessage: Message?,
        accountUserID: String,
    ) async throws(StorageError) -> PendingCallJobResolution {
        try await write { db in
            try db.execute(
                sql: "DELETE FROM jobs WHERE job_id = ?",
                arguments: [jobID],
            )
            if let missedCallMessage {
                let exists = try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM messages WHERE id = ? LIMIT 1",
                    arguments: [missedCallMessage.messageID],
                ) != nil
                if exists {
                    return .skippedExistingMessage
                }
                try missedCallMessage.save(db)
                try Self.updateConversationOnInsertMessage(
                    message: missedCallMessage,
                    accountUserID: accountUserID,
                    in: db,
                )
                return .insertedMissedCall
            }
            if let checkExistingMessageID, !checkExistingMessageID.isEmpty {
                let exists = try Int.fetchOne(
                    db,
                    sql: "SELECT 1 FROM messages WHERE id = ? LIMIT 1",
                    arguments: [checkExistingMessageID],
                ) != nil
                if exists {
                    return .skippedExistingMessage
                }
            }
            return .readyForDelivery
        }
    }
    
    package func insertLocalCallHistoryMessage(
        _ message: Message,
        accountUserID: String,
        isDisappearing: Bool,
    ) async throws(StorageError) -> (inserted: Bool, expireIn: Int64) {
        try await write { db in
            let exists = try Int.fetchOne(
                db,
                sql: "SELECT 1 FROM messages WHERE id = ? LIMIT 1",
                arguments: [message.messageID],
            ) != nil
            guard !exists else {
                return (inserted: false, expireIn: 0)
            }
            let expireIn: Int64
            if isDisappearing {
                // Only use expiration confirmed for a successfully created conversation.
                expireIn = try Int64.fetchOne(
                    db,
                    sql: "SELECT expire_in FROM conversations WHERE conversation_id = ? AND status = 1",
                    arguments: [message.conversationID],
                ) ?? 0
            } else {
                expireIn = 0
            }
            try message.save(db)
            try Self.saveExpiredMessage(
                for: message,
                accountUserID: accountUserID,
                expireIn: expireIn,
                in: db,
            )
            try Self.updateConversationOnInsertMessage(
                message: message,
                accountUserID: accountUserID,
                in: db,
            )
            return (inserted: true, expireIn: expireIn)
        }
    }
    
    private static let recallableSuffixes = [
        "_TEXT",
        "_STICKER",
        "_CONTACT",
        "_IMAGE",
        "_DATA",
        "_AUDIO",
        "_VIDEO",
        "_LIVE",
        "_POST",
        "_LOCATION",
        "_TRANSCRIPT",
    ]
    
    public static func canRecall(category: String, status: String, createdAt: String) -> Bool {
        guard status != "SENDING",
              category == "APP_CARD" || recallableSuffixes.contains(where: category.hasSuffix)
        else {
            return false
        }
        return Date(rfc3339: createdAt).map({ abs($0.timeIntervalSinceNow) < 30 * 24 * 60 * 60 }) ?? false
    }
    
    package func recallOutgoingMessage(
        messageID: String,
        conversationID: String,
        actorUserID: String,
        recallJob: Job,
    ) async throws(StorageError) -> (message: Message, transcriptChildIDs: [String])? {
        try await write { db in
            guard let target = try Message.fetchOne(db, key: messageID),
                  target.conversationID == conversationID,
                  let conversation = try Conversation.fetchOne(db, key: conversationID),
                  conversation.status != 2,
                  Self.canRecall(category: target.category, status: target.status, createdAt: target.createdAt)
            else {
                return nil
            }
            if conversation.category == "GROUP", target.userID != actorUserID {
                let privileged = try Int.fetchOne(
                    db,
                    sql: """
                    SELECT 1 FROM participants WHERE conversation_id = ? AND user_id = ?
                        AND role IN ('ADMIN', 'OWNER')
                    """,
                    arguments: [conversationID, actorUserID],
                )
                guard privileged != nil else {
                    return nil
                }
            }
            let transcriptChildIDs: [String]
            if target.category.hasSuffix("_TRANSCRIPT") {
                transcriptChildIDs = try String.fetchAll(
                    db,
                    sql: "SELECT message_id FROM transcript_messages WHERE transcript_id = ?",
                    arguments: [messageID],
                )
            } else {
                transcriptChildIDs = []
            }
            try db.execute(
                sql: """
                UPDATE messages
                SET category = 'MESSAGE_RECALL',
                    participant_id = ?,
                    status = CASE WHEN status = 'FAILED' THEN 'DELIVERED' ELSE status END,
                    content = NULL,
                    media_url = NULL,
                    media_mime_type = NULL,
                    media_size = NULL,
                    media_duration = NULL,
                    media_width = NULL,
                    media_height = NULL,
                    media_hash = NULL,
                    media_key = NULL,
                    media_digest = NULL,
                    media_status = NULL,
                    media_waveform = NULL,
                    thumb_image = NULL,
                    thumb_url = NULL,
                    name = NULL,
                    sticker_id = NULL,
                    shared_user_id = NULL,
                    quote_message_id = NULL,
                    quote_content = NULL,
                    caption = NULL
                WHERE id = ?
                """,
                arguments: [actorUserID, messageID],
            )
            try Self.cleanUpRecalledMessage(
                messageID: messageID,
                conversationID: conversationID,
                in: db,
            )
            try Self.refreshUnseenMessageCount(
                conversationID: conversationID,
                accountUserID: actorUserID,
                in: db,
            )
            try Self.insertJobIfAbsent(recallJob, in: db)
            return (target, transcriptChildIDs)
        }
    }
    
    private static func cleanUpRecalledMessage(
        messageID: String,
        conversationID: String,
        in db: Database,
    ) throws {
        try db.execute(
            sql: "DELETE FROM pin_messages WHERE message_id = ?",
            arguments: [messageID],
        )
        try db.execute(
            sql: """
            UPDATE messages
            SET content = NULL
            WHERE conversation_id = ? AND quote_message_id = ? AND category = 'MESSAGE_PIN'
            """,
            arguments: [conversationID, messageID],
        )
        try db.execute(
            sql: "DELETE FROM message_mentions WHERE message_id = ?",
            arguments: [messageID],
        )
        let tokenizedID = UserDatabaseFunctions.uuidTokenString(uuidString: messageID)
        try db.execute(
            sql: "DELETE FROM messages_fts_v3 WHERE id MATCH ?",
            arguments: [tokenizedID],
        )
        try db.execute(
            sql: "DELETE FROM transcript_messages WHERE transcript_id = ?",
            arguments: [messageID],
        )
        // Leave expired_messages alone, a recalled message disappears on time too.
        try db.execute(
            sql: """
            DELETE FROM jobs
            WHERE message_id = ?
              AND action IN ('SEND_MESSAGE', 'UPLOAD_ATTACHMENT', 'UPLOAD_TRANSCRIPT_ATTACHMENT', 'RECOVER_ATTACHMENT')
            """,
            arguments: [messageID],
        )
        let updatedQuoteContent = try Self.buildQuoteContent(for: messageID, in: db)
        try db.execute(
            sql: "UPDATE messages SET quote_content = ? WHERE conversation_id = ? AND quote_message_id = ?",
            arguments: [updatedQuoteContent, conversationID, messageID],
        )
    }
    
    static func insertFTSContentIfNeeded(
        message: Message,
        transcriptMessages: [TranscriptMessage],
        in db: Database,
    ) throws {
        guard message.status != "FAILED" else {
            return
        }
        let ftsText: String?
        if message.category.hasSuffix("_TRANSCRIPT") {
            let parts = transcriptMessages.compactMap { child in
                UserDatabaseFunctions.ftsContent(
                    category: child.category,
                    content: child.content,
                    name: child.mediaName,
                    caption: child.caption,
                )
            }
            ftsText = parts.isEmpty ? nil : parts.joined(separator: " ")
        } else {
            ftsText = UserDatabaseFunctions.ftsContent(
                category: message.category,
                content: message.content,
                name: message.name,
                caption: message.caption,
            )
        }
        guard let ftsText, !ftsText.isEmpty else {
            return
        }
        try db.execute(
            sql: """
            INSERT INTO messages_fts_v3 (conversation_id, user_id, id, content, created_at, reserved1, reserved2)
            VALUES (?, ?, ?, ?, ?, NULL, NULL)
            """,
            arguments: [
                UserDatabaseFunctions.uuidTokenString(uuidString: message.conversationID),
                UserDatabaseFunctions.uuidTokenString(uuidString: message.userID),
                UserDatabaseFunctions.uuidTokenString(uuidString: message.messageID),
                ftsText,
                UserDatabaseFunctions.unixTimeInMilliseconds(rfc3339: message.createdAt),
            ],
        )
    }
    
    private static func updateConversationOnInsertMessage(
        message: Message,
        accountUserID: String?,
        in db: Database,
    ) throws {
        try db.execute(
            sql: """
            UPDATE conversations
            SET last_message_id = ?, last_message_created_at = ?
            WHERE conversation_id = ? AND (last_message_created_at IS NULL OR ? >= last_message_created_at)
            """,
            arguments: [
                message.messageID,
                message.createdAt,
                message.conversationID,
                message.createdAt,
            ],
        )
        if let accountUserID {
            try Self.refreshUnseenMessageCount(
                conversationID: message.conversationID,
                accountUserID: accountUserID,
                in: db,
            )
        }
    }
    
    static func refreshUnseenMessageCount(
        conversationID: String,
        accountUserID: String,
        in db: Database,
    ) throws {
        try db.execute(
            sql: """
            UPDATE conversations
            SET unseen_message_count = (
                SELECT count(*) FROM messages
                WHERE conversation_id = ? AND status = 'DELIVERED' AND user_id != ?
            )
            WHERE conversation_id = ?
            """,
            arguments: [conversationID, accountUserID, conversationID],
        )
    }
    
    private struct QuoteMessageItemPayload: FetchableRecord, Codable {
        
        let messageID: String
        let conversationID: String
        let userID: String
        let category: String
        let content: String?
        let mediaURL: String?
        let mediaMimeType: String?
        let mediaSize: Int64?
        let mediaDuration: Int64?
        let mediaWidth: Int?
        let mediaHeight: Int?
        let mediaHash: String?
        let mediaKey: Data?
        let mediaDigest: Data?
        let mediaStatus: String?
        let mediaWaveform: Data?
        let thumbImage: String?
        let thumbURL: String?
        let status: String
        let participantID: String?
        let snapshotID: String?
        let name: String?
        let stickerID: String?
        let createdAt: String
        
        let userFullName: String?
        let userIdentityNumber: String?
        let userAvatarURL: String?
        let userMembership: User.Membership?
        let appID: String?
        
        let participantFullName: String?
        let participantUserID: String?
        
        let tokenIcon: String?
        let tokenName: String?
        let tokenSymbol: String?
        let tokenCollectionHash: String?
        let snapshotAmount: String?
        let snapshotAssetID: String?
        let snapshotType: String?
        let snapshotMemo: String?
        
        let assetWidth: Int?
        let assetHeight: Int?
        let assetURL: String?
        let assetType: String?
        let assetCategory: String?
        
        let actionName: String?
        
        let sharedUserID: String?
        let sharedUserFullName: String?
        let sharedUserIdentityNumber: String?
        let sharedUserAvatarURL: String?
        let sharedUserAppID: String?
        let sharedUserIsVerified: Bool?
        let sharedUserMembership: User.Membership?
        
        let mentionsJSON: Data?
        let hasMentionRead: Bool?
        let isPinned: Bool?
        let isStickerAdded: Bool?
        let albumID: String?
        let expireIn: Int64?
        let caption: String?
        
        enum CodingKeys: String, CodingKey {
            case messageID = "id"
            case conversationID = "conversation_id"
            case userID = "user_id"
            case category
            case content
            case mediaURL = "media_url"
            case mediaMimeType = "media_mime_type"
            case mediaSize = "media_size"
            case mediaDuration = "media_duration"
            case mediaWidth = "media_width"
            case mediaHeight = "media_height"
            case mediaHash = "media_hash"
            case mediaKey = "media_key"
            case mediaDigest = "media_digest"
            case mediaStatus = "media_status"
            case mediaWaveform = "media_waveform"
            case thumbImage = "thumb_image"
            case thumbURL = "thumb_url"
            case status
            case participantID = "participant_id"
            case snapshotID = "snapshot_id"
            case name
            case stickerID = "sticker_id"
            case createdAt = "created_at"
            
            case userFullName
            case userIdentityNumber
            case userAvatarURL = "userAvatarUrl"
            case userMembership
            case appID = "appId"
            
            case participantFullName
            case participantUserID = "participantUserId"
            
            case tokenIcon = "token_icon"
            case tokenName = "token_name"
            case tokenSymbol = "token_symbol"
            case tokenCollectionHash = "token_collection_hash"
            case snapshotAmount = "snapshot_amount"
            case snapshotAssetID = "snapshot_asset_id"
            case snapshotType = "snapshot_type"
            case snapshotMemo = "snapshot_memo"
            
            case assetWidth
            case assetHeight
            case assetURL = "assetUrl"
            case assetType
            case assetCategory
            
            case actionName
            
            case sharedUserID = "sharedUserId"
            case sharedUserFullName
            case sharedUserIdentityNumber
            case sharedUserAvatarURL = "sharedUserAvatarUrl"
            case sharedUserAppID = "sharedUserAppId"
            case sharedUserIsVerified
            case sharedUserMembership
            
            case mentionsJSON = "mentions"
            case hasMentionRead
            case isPinned = "pinned"
            case isStickerAdded
            case albumID = "album_id"
            case expireIn = "expire_in"
            case caption
        }
        
    }
    
    private static func buildQuoteContent(
        for quoteMessageID: String,
        in db: Database,
    ) throws -> Data? {
        guard let item = try QuoteMessageItemPayload.fetchOne(
            db,
            sql: """
            SELECT m.id, m.conversation_id, m.user_id, m.category, m.content, m.media_url, m.media_mime_type,
                   m.media_size, m.media_duration, m.media_width, m.media_height, m.media_hash, m.media_key,
                   m.media_digest, m.media_status, m.media_waveform, m.thumb_image, m.thumb_url, m.status,
                   m.participant_id, m.snapshot_id, m.name, m.sticker_id, m.created_at,
                   u.full_name AS userFullName, u.identity_number AS userIdentityNumber,
                   u.avatar_url AS userAvatarUrl, u.app_id AS appId, u.membership AS userMembership,
                   u1.full_name AS participantFullName, u1.user_id AS participantUserId,
                   COALESCE(a.icon_url, t.icon_url) AS token_icon,
                   COALESCE(a.name, t.name) AS token_name,
                   COALESCE(a.symbol, t.symbol) AS token_symbol,
                   t.collection_hash AS token_collection_hash,
                   COALESCE(s.amount, ss.amount) AS snapshot_amount,
                   COALESCE(s.asset_id, ss.asset_id) AS snapshot_asset_id,
                   COALESCE(s.type, ss.type) AS snapshot_type,
                   COALESCE(s.memo, ss.memo) AS snapshot_memo,
                   st.asset_width AS assetWidth, st.asset_height AS assetHeight,
                   st.asset_url AS assetUrl, st.asset_type AS assetType, alb.category AS assetCategory,
                   m.action AS actionName, m.shared_user_id AS sharedUserId,
                   su.full_name AS sharedUserFullName, su.identity_number AS sharedUserIdentityNumber,
                   su.avatar_url AS sharedUserAvatarUrl, su.app_id AS sharedUserAppId,
                   su.is_verified AS sharedUserIsVerified, su.membership AS sharedUserMembership,
                   mm.mentions, mm.has_read AS hasMentionRead,
                   CASE WHEN (SELECT 1 FROM pin_messages WHERE message_id = m.id) IS NULL THEN 0 ELSE 1 END AS pinned,
                   alb.added AS isStickerAdded, m.album_id, em.expire_in AS expire_in, m.caption
            FROM messages m
            LEFT JOIN users u ON m.user_id = u.user_id
            LEFT JOIN users u1 ON m.participant_id = u1.user_id
            LEFT JOIN snapshots s ON m.snapshot_id = s.snapshot_id
            LEFT JOIN safe_snapshots ss ON m.snapshot_id = ss.snapshot_id
            LEFT JOIN assets a ON s.asset_id = a.asset_id
            LEFT JOIN tokens t ON ss.asset_id = t.asset_id
            LEFT JOIN stickers st ON m.sticker_id = st.sticker_id
            LEFT JOIN albums alb ON alb.album_id = (
                SELECT album_id FROM sticker_relationships sr WHERE sr.sticker_id = m.sticker_id LIMIT 1
            )
            LEFT JOIN users su ON m.shared_user_id = su.user_id
            LEFT JOIN message_mentions mm ON m.id = mm.message_id
            LEFT JOIN expired_messages em ON m.id = em.message_id
            WHERE m.id = ? AND m.status <> 'FAILED'
            LIMIT 1
            """,
            arguments: [quoteMessageID],
        ) else {
            return nil
        }
        return try? JSONEncoder.default.encode(item)
    }
    
    private static func expirationTimestamp(start: Int64, duration: Int64) -> Int64 {
        let (end, overflow) = start.addingReportingOverflow(duration)
        return overflow ? Int64.max : end
    }
    
    private static func creationDate(of message: Message) -> Date {
        Date(rfc3339: message.createdAt) ?? Date()
    }
    
    /// Messages of `accountUserID` are never marked as read here, so they count from creation in any
    /// status, even if they can't be decrypted. Pass nil for a message that is yet to be sent.
    private static func saveExpiredMessage(
        for message: Message,
        accountUserID: String?,
        expireIn: Int64,
        in db: Database,
    ) throws {
        guard expireIn > 0, !message.category.hasPrefix("SYSTEM_") else {
            return
        }
        let expireAt: Int64?
        if message.status == "SENT" || message.status == "READ" || message.userID == accountUserID {
            expireAt = expirationTimestamp(
                start: Int64(creationDate(of: message).timeIntervalSince1970),
                duration: expireIn,
            )
        } else {
            expireAt = nil
        }
        try ExpiredMessage(
            messageID: message.messageID,
            expireIn: expireIn,
            expireAt: expireAt,
        ).save(db)
    }
    
    private static func insertJobIfAbsent(_ job: Job, in db: Database) throws {
        try db.execute(
            sql: """
            INSERT OR IGNORE INTO jobs (
                job_id, priority, blaze_message, blaze_message_data, action, category,
                conversation_id, user_id, resend_message_id, message_id, status, session_id
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                job.jobID,
                job.priority,
                job.blazeMessage,
                job.blazeMessageData,
                job.action,
                job.category,
                job.conversationID,
                job.userID,
                job.resendMessageID,
                job.messageID,
                job.status,
                job.sessionID,
            ],
        )
    }
    
}
