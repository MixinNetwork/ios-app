import Foundation

public struct AccountUserDefaults: @unchecked Sendable {
    
    public let identityNumber: String
    package let base: AppGroupUserDefaults
    
    public var global: AppGroupUserDefaults.ScopeAccessor<AppGroupUserDefaults.Global> {
        base.global
    }
    
    public var signal: AppGroupUserDefaults.ScopeAccessor<AppGroupUserDefaults.Signal> {
        base.signal
    }
    
    public var account: AppGroupUserDefaults.ScopeAccessor<AppGroupUserDefaults.Account> {
        base.account
    }
    
    public var crypto: AppGroupUserDefaults.ScopeAccessor<AppGroupUserDefaults.Crypto> {
        base.crypto
    }
    
    public var user: AppGroupUserDefaults.ScopeAccessor<AppGroupUserDefaults.User> {
        AppGroupUserDefaults.ScopeAccessor(
            userDefaults: base.userDefaults,
            namespace: .user(identityNumber: identityNumber),
        )
    }
    
    public var database: AppGroupUserDefaults.ScopeAccessor<AppGroupUserDefaults.Database> {
        AppGroupUserDefaults.ScopeAccessor(
            userDefaults: base.userDefaults,
            namespace: .database(identityNumber: identityNumber),
        )
    }
    
    public var wallet: AppGroupUserDefaults.ScopeAccessor<AppGroupUserDefaults.Wallet> {
        AppGroupUserDefaults.ScopeAccessor(
            userDefaults: base.userDefaults,
            namespace: .wallet(identityNumber: identityNumber),
        )
    }
    
    init(base: AppGroupUserDefaults, identityNumber: String) {
        self.base = base
        self.identityNumber = identityNumber
    }
    
}
