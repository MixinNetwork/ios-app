import Foundation
import GRDB

extension UserStore {
    
    public typealias Jobs = JobsTable<UserStore>
    
    public struct JobsTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        enum IncomingSync: String {
            case conversation = "REFRESH_INCOMING_CONVERSATION"
            case user = "REFRESH_INCOMING_USER"
            
            var jobIDPrefix: String {
                rawValue + ":"
            }
            
            func jobID(for id: String) -> String {
                jobIDPrefix + id
            }
        }
        
        // Legacy CreateConversationJob rediscovered unsent conversations on every launch.
        // Include empty legacy categories that older imports skipped even with their marker set.
        static func importPendingIncomingSyncs(in db: Database) throws {
            try db.execute(
                sql: """
                INSERT OR IGNORE INTO jobs (job_id, priority, action, conversation_id)
                SELECT ? || conversation_id, 0, ?, conversation_id FROM conversations
                WHERE status = 0 AND category IN ('GROUP', 'CONTACT', '')
                """,
                arguments: [IncomingSync.conversation.jobIDPrefix, IncomingSync.conversation.rawValue],
            )
            // A previous client may have committed a bot profile before its app capabilities.
            try db.execute(
                sql: """
                INSERT OR IGNORE INTO jobs (job_id, priority, action, user_id)
                SELECT ? || user_id, 0, ?, user_id FROM users
                WHERE NULLIF(app_id, '') IS NOT NULL AND NOT EXISTS (
                    SELECT 1 FROM apps WHERE apps.app_id = users.app_id
                )
                """,
                arguments: [IncomingSync.user.jobIDPrefix, IncomingSync.user.rawValue],
            )
            let importKey = "imported-incoming-sync-jobs"
            guard try Property.fetchOne(db, key: importKey) == nil else {
                return
            }
            try db.execute(
                sql: """
                INSERT OR IGNORE INTO jobs (job_id, priority, action, conversation_id)
                SELECT ? || conversation_id, 0, ?, conversation_id FROM conversations
                WHERE category IS NULL AND status = 0
                """,
                arguments: [IncomingSync.conversation.jobIDPrefix, IncomingSync.conversation.rawValue],
            )
            try db.execute(
                sql: """
                INSERT OR IGNORE INTO jobs (job_id, priority, action, user_id)
                SELECT DISTINCT ? || user_id, 0, ?, user_id FROM participants
                WHERE status = 0 AND user_id != '' AND NOT EXISTS (
                    SELECT 1 FROM users WHERE users.user_id = participants.user_id
                )
                """,
                arguments: [IncomingSync.user.jobIDPrefix, IncomingSync.user.rawValue],
            )
            try db.execute(sql: "UPDATE participants SET status = 1 WHERE status = 0 AND user_id IN (SELECT user_id FROM users)")
            try db.execute(
                sql: "INSERT INTO properties (key, value, updated_at) VALUES (?, '1', datetime('now'))",
                arguments: [importKey],
            )
        }
        
        @discardableResult
        public func insert(_ job: Job) async throws(Executor.DatabaseFailure) -> Job {
            try await database.write { db in
                var mutableJob = job
                try mutableJob.insert(db)
                return mutableJob
            }
        }
        
        public func insertIfAbsent(_ job: Job) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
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
        
        public func insertBatchIfAbsent(_ jobs: [Job]) async throws(Executor.DatabaseFailure) {
            guard !jobs.isEmpty else {
                return
            }
            try await database.write { db in
                for job in jobs {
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
        }
        
        package func enqueueAttachmentRecovery(messageIDs: [String]) async throws(Executor.DatabaseFailure) {
            guard !messageIDs.isEmpty else {
                return
            }
            try await database.write { db in
                let placeholders = Array(repeating: "?", count: messageIDs.count).joined(separator: ",")
                var queuedIDs = try String.fetchSet(
                    db,
                    sql: "SELECT message_id FROM jobs WHERE action = 'RECOVER_ATTACHMENT' AND message_id IN (\(placeholders))",
                    arguments: StatementArguments(messageIDs),
                )
                for messageID in messageIDs where queuedIDs.insert(messageID).inserted {
                    var job = Job(
                        jobID: UUID().uuidString.lowercased(),
                        priority: Job.Priority.sendAckMessage.rawValue,
                        action: Job.Action.recoverAttachment.rawValue,
                        category: Job.Category.task.rawValue,
                        messageID: messageID,
                    )
                    try job.insert(db)
                }
            }
        }
        
        package func outgoingJobs(after previous: Job?, limit: Int) async throws(Executor.DatabaseFailure) -> [Job] {
            try await database.read { db in
                try Job.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM jobs
                    WHERE action IN ('SEND_MESSAGE', 'RESEND_MESSAGE')
                      AND (? IS NULL OR priority < ? OR (priority = ? AND orderId > ?))
                    ORDER BY priority DESC, orderId ASC LIMIT ?
                    """,
                    arguments: [previous?.priority, previous?.priority, previous?.priority, previous?.orderID, limit],
                )
            }
        }
        
        package func fetchQueuedCallMessageJobs(after previous: Job?, limit: Int) async throws(Executor.DatabaseFailure) -> [Job] {
            try await database.read { db in
                try Job.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM jobs
                    WHERE action = 'SEND_MESSAGE'
                      AND blaze_message IS NOT NULL
                      AND (? IS NULL OR priority < ? OR (priority = ? AND orderId > ?))
                    ORDER BY priority DESC, orderId ASC LIMIT ?
                    """,
                    arguments: [previous?.priority, previous?.priority, previous?.priority, previous?.orderID, limit],
                )
            }
        }
        
        package func fetchPendingCallJobs(limit: Int) async throws(Executor.DatabaseFailure) -> [Job] {
            try await database.read { db in
                try Job.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM jobs
                    WHERE action = 'PENDING_WEBRTC'
                    ORDER BY priority DESC, orderId ASC
                    LIMIT ?
                    """,
                    arguments: [limit],
                )
            }
        }
        
        package func outgoingMessages(
            ids: [String],
        ) async throws(Executor.DatabaseFailure) -> [String: (category: String, conversationID: String)] {
            guard !ids.isEmpty else {
                return [:]
            }
            return try await database.read { db in
                let idPlaceholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
                let rows = try Row.fetchCursor(
                    db,
                    sql: """
                    SELECT id, category, conversation_id FROM messages
                    WHERE id IN (\(idPlaceholders))
                    """,
                    arguments: StatementArguments(ids),
                )
                var messages: [String: (category: String, conversationID: String)] = [:]
                while let row = try rows.next() {
                    messages[row["id"]] = (row["category"], row["conversation_id"])
                }
                return messages
            }
        }
        
        public func fetchNext(
            category: String,
            limit: Int,
        ) async throws(Executor.DatabaseFailure) -> [Job] {
            try await database.read { db in
                try Job.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM jobs
                    WHERE category = ?
                    ORDER BY priority DESC, orderId ASC
                    LIMIT ?
                    """,
                    arguments: [category, limit],
                )
            }
        }
        
        public func fetchNext(
            actions: [String],
            limit: Int,
        ) async throws(Executor.DatabaseFailure) -> [Job] {
            guard !actions.isEmpty else {
                return []
            }
            let placeholders = Array(repeating: "?", count: actions.count).joined(separator: ", ")
            return try await database.read { db in
                var arguments: [any DatabaseValueConvertible] = actions
                arguments.append(limit)
                return try Job.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM jobs
                    WHERE action IN (\(placeholders))
                    ORDER BY priority DESC, orderId ASC
                    LIMIT ?
                    """,
                    arguments: StatementArguments(arguments),
                )
            }
        }
        
        public func fetchNext(
            actions: [String],
            excludingConversationIDs: [String],
            limit: Int,
        ) async throws(Executor.DatabaseFailure) -> [Job] {
            guard !actions.isEmpty else {
                return []
            }
            guard !excludingConversationIDs.isEmpty else {
                return try await fetchNext(actions: actions, limit: limit)
            }
            let actionPlaceholders = Array(repeating: "?", count: actions.count).joined(separator: ", ")
            let excludedPlaceholders = Array(repeating: "?", count: excludingConversationIDs.count).joined(separator: ", ")
            return try await database.read { db in
                var arguments: [any DatabaseValueConvertible] = actions
                arguments.append(contentsOf: excludingConversationIDs)
                arguments.append(limit)
                return try Job.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM jobs
                    WHERE action IN (\(actionPlaceholders))
                      AND (conversation_id IS NULL OR conversation_id NOT IN (\(excludedPlaceholders)))
                    ORDER BY priority DESC, orderId ASC
                    LIMIT ?
                    """,
                    arguments: StatementArguments(arguments),
                )
            }
        }
        
        public func fetchNext(
            excludingActions: [String],
            limit: Int,
        ) async throws(Executor.DatabaseFailure) -> [Job] {
            guard !excludingActions.isEmpty else {
                return try await fetchAllOrdered(limit: limit)
            }
            let placeholders = Array(repeating: "?", count: excludingActions.count).joined(separator: ", ")
            return try await database.read { db in
                var arguments: [any DatabaseValueConvertible] = excludingActions
                arguments.append(limit)
                return try Job.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM jobs
                    WHERE action NOT IN (\(placeholders))
                    ORDER BY priority DESC, orderId ASC
                    LIMIT ?
                    """,
                    arguments: StatementArguments(arguments),
                )
            }
        }
        
        public func fetchAllOrdered(limit: Int) async throws(Executor.DatabaseFailure) -> [Job] {
            try await database.read { db in
                try Job.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM jobs
                    ORDER BY priority DESC, orderId ASC
                    LIMIT ?
                    """,
                    arguments: [limit],
                )
            }
        }
        
        public func fetch(id jobID: String) async throws(Executor.DatabaseFailure) -> Job? {
            try await database.read { db in
                try Job.fetchOne(
                    db,
                    sql: "SELECT * FROM jobs WHERE job_id = ?",
                    arguments: [jobID],
                )
            }
        }
        
        public func count() async throws(Executor.DatabaseFailure) -> Int {
            try await database.read { db in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM jobs") ?? 0
            }
        }
        
        public func updateBlazeMessage(
            jobID: String,
            blazeMessage: Data,
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE jobs SET blaze_message = ? WHERE job_id = ?",
                    arguments: [blazeMessage, jobID],
                )
            }
        }
        
        public func replaceJob(
            id jobID: String,
            with replacements: [Job],
        ) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                for job in replacements {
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
                try db.execute(
                    sql: "DELETE FROM jobs WHERE job_id = ?",
                    arguments: [jobID],
                )
            }
        }
        
        package func delete(_ job: Job) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM jobs WHERE orderId = ? AND job_id = ?",
                    arguments: [job.orderID, job.jobID],
                )
            }
        }
        
        public func delete(id jobID: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM jobs WHERE job_id = ?",
                    arguments: [jobID],
                )
            }
        }
        
        public func delete(ids jobIDs: [String]) async throws(Executor.DatabaseFailure) {
            guard !jobIDs.isEmpty else {
                return
            }
            let placeholders = Array(repeating: "?", count: jobIDs.count).joined(separator: ", ")
            try await database.write { db in
                try db.execute(
                    sql: "DELETE FROM jobs WHERE job_id IN (\(placeholders))",
                    arguments: StatementArguments(jobIDs),
                )
            }
        }
        
        public func delete(
            messageID: String,
            actions: [String],
        ) async throws(Executor.DatabaseFailure) {
            guard !actions.isEmpty else {
                return
            }
            let placeholders = Array(repeating: "?", count: actions.count).joined(separator: ", ")
            try await database.write { db in
                var arguments: [any DatabaseValueConvertible] = [messageID]
                arguments.append(contentsOf: actions)
                try db.execute(
                    sql: "DELETE FROM jobs WHERE message_id = ? AND action IN (\(placeholders))",
                    arguments: StatementArguments(arguments),
                )
            }
        }
        
        public func deleteSessionJobs() async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    DELETE FROM jobs
                    WHERE action IN ('SEND_SESSION_MESSAGE', 'SEND_SESSION_MESSAGES')
                    """,
                )
            }
        }
        
    }
    
}
