/// Signal tables use the Signal database, never the user or staging database.
public protocol SignalDatabaseExecutor: DatabaseExecutor {}

extension SignalDatabaseExecutor {
    
    public var identities: SignalStore.IdentitiesTable<Self> {
        SignalStore.IdentitiesTable(database: self)
    }
    
    public var preKeys: SignalStore.PreKeysTable<Self> {
        SignalStore.PreKeysTable(database: self)
    }
    
    public var ratchetSenderKeys: SignalStore.RatchetSenderKeysTable<Self> {
        SignalStore.RatchetSenderKeysTable(database: self)
    }
    
    public var senderKeys: SignalStore.SenderKeysTable<Self> {
        SignalStore.SenderKeysTable(database: self)
    }
    
    public var sessions: SignalStore.SessionsTable<Self> {
        SignalStore.SessionsTable(database: self)
    }
    
    public var signedPreKeys: SignalStore.SignedPreKeysTable<Self> {
        SignalStore.SignedPreKeysTable(database: self)
    }
    
}
