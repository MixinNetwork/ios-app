import Foundation

extension AppGroupUserDefaults {
    
    public enum Crypto: Sendable {}
    
    public var crypto: ScopeAccessor<Crypto> {
        ScopeAccessor(userDefaults: userDefaults, namespace: .crypto)
    }
    
}

extension AppGroupUserDefaults.Key where Scope == AppGroupUserDefaults.Crypto {
    
    public static var statusOffset: AppGroupUserDefaults.Key<AppGroupUserDefaults.Crypto, Int64?> {
        .init("status_offset", defaultValue: nil)
    }
    
    public static var prekeyOffset: AppGroupUserDefaults.Key<AppGroupUserDefaults.Crypto, UInt32?> {
        .init("prekey_offset", defaultValue: nil)
    }
    
    public static var signedPrekeyOffset: AppGroupUserDefaults.Key<AppGroupUserDefaults.Crypto, UInt32?> {
        .init("signed_prekey_offset", defaultValue: nil)
    }
    
    public static var isPrekeyLoaded: AppGroupUserDefaults.Key<AppGroupUserDefaults.Crypto, Bool> {
        .init("prekey_loaded", defaultValue: false)
    }
    
    public static var isSessionSynchronized: AppGroupUserDefaults.Key<AppGroupUserDefaults.Crypto, Bool> {
        .init("session_synchronized", defaultValue: false)
    }
    
    public static var oneTimePrekeyRefreshDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Crypto, Date?> {
        .init("one_time_prekey_refresh_date", defaultValue: nil)
    }
    
    public static var iterator: AppGroupUserDefaults.Key<AppGroupUserDefaults.Crypto, UInt64> {
        .init("iterator", defaultValue: 1)
    }
    
    public static var externalSchemesRefreshDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Crypto, Date> {
        .init("external_schemes_refresh_date", defaultValue: .distantPast)
    }
    
}

extension AppGroupUserDefaults.ScopeAccessor where Scope == AppGroupUserDefaults.Crypto {
    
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
