import Foundation
import os

final class UserDefaultsAccess: @unchecked Sendable {
    
    private let defaults: AppGroupUserDefaults
    private let lock = OSAllocatedUnfairLock()
    
    private var isInvalidated = false
    
    init(defaults: AppGroupUserDefaults) {
        self.defaults = defaults
    }
    
    func invalidate() {
        lock.withLock {
            isInvalidated = true
        }
    }
    
    func read<Scope, Value>(
        _ key: AppGroupUserDefaults.Key<Scope, Value>,
        namespace: AppGroupUserDefaults.Namespace?,
    ) -> Value {
        defaults.read(key, namespace: namespace)
    }
    
    func write<Scope, Value>(
        _ value: Value,
        for key: AppGroupUserDefaults.Key<Scope, Value>,
        namespace: AppGroupUserDefaults.Namespace?,
    ) {
        lock.withLockUnchecked {
            guard !isInvalidated else {
                return
            }
            defaults.write(value, for: key, namespace: namespace)
        }
    }
    
    func remove<Scope, Value>(
        _ key: AppGroupUserDefaults.Key<Scope, Value>,
        namespace: AppGroupUserDefaults.Namespace?,
    ) {
        lock.withLock {
            guard !isInvalidated else {
                return
            }
            defaults.remove(key, namespace: namespace)
        }
    }
    
    func modify<Scope, Value>(
        _ key: AppGroupUserDefaults.Key<Scope, Value>,
        namespace: AppGroupUserDefaults.Namespace?,
        _ transform: (inout Value) -> Void,
    ) {
        lock.withLockUnchecked {
            guard !isInvalidated else {
                return
            }
            var value = defaults.read(key, namespace: namespace)
            transform(&value)
            defaults.write(value, for: key, namespace: namespace)
        }
    }
    
}

public struct UserDefaultsService: Sendable {
    
    public typealias Global = ScopeAccessor<AppGroupUserDefaults.Global>
    public typealias Signal = ScopeAccessor<AppGroupUserDefaults.Signal>
    public typealias Account = ScopeAccessor<AppGroupUserDefaults.Account>
    public typealias Crypto = ScopeAccessor<AppGroupUserDefaults.Crypto>
    public typealias User = ScopeAccessor<AppGroupUserDefaults.User>
    public typealias Database = ScopeAccessor<AppGroupUserDefaults.Database>
    public typealias Wallet = ScopeAccessor<AppGroupUserDefaults.Wallet>
    
    public struct ScopeAccessor<Scope>: Sendable {
        
        private let access: UserDefaultsAccess
        private let namespace: AppGroupUserDefaults.Namespace?
        
        fileprivate init(
            access: UserDefaultsAccess,
            namespace: AppGroupUserDefaults.Namespace?,
        ) {
            self.access = access
            self.namespace = namespace
        }
        
        public subscript<Value>(
            _ key: AppGroupUserDefaults.Key<Scope, Value>,
        ) -> Value {
            get { access.read(key, namespace: namespace) }
            nonmutating set { access.write(newValue, for: key, namespace: namespace) }
        }
        
        public func remove<Value>(
            _ key: AppGroupUserDefaults.Key<Scope, Value>,
        ) {
            access.remove(key, namespace: namespace)
        }
        
        public func modify<Value>(
            _ key: AppGroupUserDefaults.Key<Scope, Value>,
            _ transform: (inout Value) -> Void,
        ) {
            access.modify(key, namespace: namespace, transform)
        }
        
    }
    
    public let global: Global
    public let signal: Signal
    public let account: Account
    public let crypto: Crypto
    public let user: User
    public let database: Database
    public let wallet: Wallet
    
    init(
        access: UserDefaultsAccess,
        identityNumber: String,
    ) {
        self.global = Global(access: access, namespace: nil)
        self.signal = Signal(access: access, namespace: .signal)
        self.account = Account(access: access, namespace: .account)
        self.crypto = Crypto(access: access, namespace: .crypto)
        self.user = User(access: access, namespace: .user(identityNumber: identityNumber))
        self.database = Database(access: access, namespace: .database(identityNumber: identityNumber))
        self.wallet = Wallet(access: access, namespace: .wallet(identityNumber: identityNumber))
    }
    
}

public struct OnboardingUserDefaultsService: Sendable {
    
    public let global: UserDefaultsService.Global
    public let signal: UserDefaultsService.Signal
    public let account: UserDefaultsService.Account
    public let crypto: UserDefaultsService.Crypto
    
    init(access: UserDefaultsAccess) {
        self.global = UserDefaultsService.Global(access: access, namespace: nil)
        self.signal = UserDefaultsService.Signal(access: access, namespace: .signal)
        self.account = UserDefaultsService.Account(access: access, namespace: .account)
        self.crypto = UserDefaultsService.Crypto(access: access, namespace: .crypto)
    }
    
}

extension UserDefaultsService.ScopeAccessor where Scope == AppGroupUserDefaults.Global {
    
    public func setAppPublicKey(_ publicKey: Data, for appID: String) {
        modify(.appPublicKey) { table in
            table[appID] = publicKey
        }
    }
    
}

extension UserDefaultsService.ScopeAccessor where Scope == AppGroupUserDefaults.Signal {
    
    public func clearAll() {
        remove(.registrationID)
        remove(.privateKey)
        remove(.publicKey)
    }
    
}

extension UserDefaultsService.ScopeAccessor where Scope == AppGroupUserDefaults.Crypto {
    
    public func clearAll() {
        remove(.statusOffset)
        remove(.prekeyOffset)
        remove(.signedPrekeyOffset)
        remove(.isPrekeyLoaded)
        remove(.isSessionSynchronized)
        remove(.oneTimePrekeyRefreshDate)
        remove(.iterator)
    }
    
}
