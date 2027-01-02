import Foundation

public final class SignalKeyStore: Sendable {
    
    public static let localIdentityAddress = "-1"
    
    public let store: SignalStore
    public let localAccountID: String?
    
    public init(store: SignalStore) {
        self.store = store
        self.localAccountID = nil
    }
    
    public init(store: SignalStore, localAccountID: String?) {
        self.store = store
        self.localAccountID = localAccountID
    }
    
}
