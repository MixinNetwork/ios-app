import Foundation

extension AppGroupUserDefaults {
    
    public enum Signal: Sendable {}
    
    public var signal: ScopeAccessor<Signal> {
        ScopeAccessor(userDefaults: userDefaults, namespace: .signal)
    }
    
}

extension AppGroupUserDefaults.Key where Scope == AppGroupUserDefaults.Signal {
    
    public static var registrationID: AppGroupUserDefaults.Key<AppGroupUserDefaults.Signal, UInt32> {
        .init("registration_id", defaultValue: 0)
    }
    
    public static var privateKey: AppGroupUserDefaults.Key<AppGroupUserDefaults.Signal, Data> {
        .init("private_key", defaultValue: Data())
    }
    
    public static var publicKey: AppGroupUserDefaults.Key<AppGroupUserDefaults.Signal, Data> {
        .init("public_key", defaultValue: Data())
    }
    
}

extension AppGroupUserDefaults.ScopeAccessor where Scope == AppGroupUserDefaults.Signal {
    
    public func clearAll() {
        remove(.registrationID)
        remove(.privateKey)
        remove(.publicKey)
    }
    
}
