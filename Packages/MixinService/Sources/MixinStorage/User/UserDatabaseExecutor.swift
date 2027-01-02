import GRDB

/// Only executors for mixin.db have access to user tables.
public protocol UserDatabaseExecutor: DatabaseExecutor {
    
    /// Transfer freshly fetched, possibly mutable presentation records to the caller.
    func readChat<T>(
        _ operation: @Sendable (UserStore.Chat) throws -> T,
    ) async throws(DatabaseFailure) -> sending T
    
}

extension UserStore: UserDatabaseExecutor {
    
    public typealias DatabaseFailure = StorageError
    
    /// A single read transaction shared by related queries. Valid only inside readChat.
    public struct Chat {
        
        let db: Database
        
        fileprivate init(db: Database) {
            self.db = db
        }
        
        public func fetchAll<Record: FetchableRecord>(
            sql: String,
            arguments: StatementArguments,
        ) throws -> [Record] {
            try Record.fetchAll(db, sql: sql, arguments: arguments)
        }
        
    }
    
    @concurrent
    public func readChat<T>(
        _ operation: @Sendable (Chat) throws -> T,
    ) async throws(StorageError) -> sending T {
        try readSync { db in
            try operation(Chat(db: db))
        }
    }
    
    public func readChatSync<T>(
        _ operation: (Chat) throws -> T,
    ) throws(StorageError) -> T {
        try readSync { db in
            try operation(Chat(db: db))
        }
    }
    
}

extension UserDatabaseExecutor {
    
    public var apps: UserStore.AppsTable<Self> {
        UserStore.AppsTable(database: self)
    }
    
    public var chains: UserStore.ChainsTable<Self> {
        UserStore.ChainsTable(database: self)
    }
    
    public var circles: UserStore.CirclesTable<Self> {
        UserStore.CirclesTable(database: self)
    }
    
    public var conversations: UserStore.ConversationsTable<Self> {
        UserStore.ConversationsTable(database: self)
    }
    
    public var expiredMessages: UserStore.ExpiredMessagesTable<Self> {
        UserStore.ExpiredMessagesTable(database: self)
    }
    
    public var inscriptions: UserStore.InscriptionsTable<Self> {
        UserStore.InscriptionsTable(database: self)
    }
    
    public var jobs: UserStore.JobsTable<Self> {
        UserStore.JobsTable(database: self)
    }
    
    public var messageHistory: UserStore.MessageHistoryRecords<Self> {
        UserStore.MessageHistoryRecords(database: self)
    }
    
    public var messageMentions: UserStore.MessageMentionsTable<Self> {
        UserStore.MessageMentionsTable(database: self)
    }
    
    public var messages: UserStore.MessagesTable<Self> {
        UserStore.MessagesTable(database: self)
    }
    
    public var participantSessions: UserStore.ParticipantSessionsTable<Self> {
        UserStore.ParticipantSessionsTable(database: self)
    }
    
    public var participants: UserStore.ParticipantsTable<Self> {
        UserStore.ParticipantsTable(database: self)
    }
    
    public var pinMessages: UserStore.PinMessagesTable<Self> {
        UserStore.PinMessagesTable(database: self)
    }
    
    public var properties: UserStore.PropertiesTable<Self> {
        UserStore.PropertiesTable(database: self)
    }
    
    public var resendSessionMessages: UserStore.ResendSessionMessagesTable<Self> {
        UserStore.ResendSessionMessagesTable(database: self)
    }
    
    public var safeSnapshots: UserStore.SafeSnapshotsTable<Self> {
        UserStore.SafeSnapshotsTable(database: self)
    }
    
    public var stickers: UserStore.StickersTable<Self> {
        UserStore.StickersTable(database: self)
    }
    
    public var tokens: UserStore.TokensTable<Self> {
        UserStore.TokensTable(database: self)
    }
    
    public var transcriptMessages: UserStore.TranscriptMessagesTable<Self> {
        UserStore.TranscriptMessagesTable(database: self)
    }
    
    public var users: UserStore.UsersTable<Self> {
        UserStore.UsersTable(database: self)
    }
    
    public func resetLoginState(sessionID: String) async throws(DatabaseFailure) {
        try await write { db in
            try db.execute(sql: "UPDATE participant_session SET sent_to_server = NULL")
            try db.execute(sql: "DELETE FROM participant_session WHERE session_id = ?", arguments: [sessionID])
            try db.execute(sql: "DELETE FROM outputs")
            try db.execute(sql: "DELETE FROM raw_transactions")
            try db.execute(sql: "UPDATE tokens_extra SET balance = NULL")
        }
    }
    
}
