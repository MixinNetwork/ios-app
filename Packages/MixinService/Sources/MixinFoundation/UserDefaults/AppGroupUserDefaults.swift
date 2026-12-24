import Foundation

public struct AppGroupUserDefaults: @unchecked Sendable {
    
    public enum Namespace: Sendable {
        case signal
        case crypto
        case account
        case user(identityNumber: String)
        case database(identityNumber: String)
        case wallet(identityNumber: String)
        
        public var stringValue: String {
            switch self {
            case .signal:
                return "signal"
            case .crypto:
                return "crypto"
            case .account:
                return "account"
            case let .user(identityNumber):
                return "user." + identityNumber
            case let .database(identityNumber):
                return "database." + identityNumber
            case let .wallet(identityNumber):
                return "wallet." + identityNumber
            }
        }
    }
    
    public struct Key<Scope, Value: Sendable>: Sendable {
        
        public let suffix: String
        public let defaultValue: Value
        
        package let decode: @Sendable (Any?) -> Value
        package let encode: @Sendable (Value) -> Any?
        
        init(
            _ suffix: String,
            defaultValue: Value,
        ) {
            self.suffix = suffix
            self.defaultValue = defaultValue
            self.decode = { rawValue in
                rawValue as? Value ?? defaultValue
            }
            self.encode = { value in
                if let optional = value as? any AnyOptional, optional.isNil {
                    return nil
                }
                return value
            }
        }
        
        public func fullKey(in namespace: Namespace?) -> String {
            AppGroupUserDefaults.wrappedKey(forNamespace: namespace, key: suffix)
        }
        
    }
    
    public struct ScopeAccessor<Scope>: @unchecked Sendable {
        
        private let userDefaults: UserDefaults
        private let namespace: Namespace?
        
        init(
            userDefaults: UserDefaults,
            namespace: Namespace?,
        ) {
            self.userDefaults = userDefaults
            self.namespace = namespace
        }
        
        public subscript<Value>(_ key: Key<Scope, Value>) -> Value {
            get {
                read(key)
            }
            nonmutating set {
                write(newValue, for: key)
            }
        }
        
        public func read<Value>(
            _ key: Key<Scope, Value>,
        ) -> Value {
            let fullKey = key.fullKey(in: namespace)
            return key.decode(userDefaults.object(forKey: fullKey))
        }
        
        public func write<Value>(
            _ value: Value,
            for key: Key<Scope, Value>,
        ) {
            let fullKey = key.fullKey(in: namespace)
            if let encoded = key.encode(value) {
                userDefaults.set(encoded, forKey: fullKey)
            } else {
                userDefaults.removeObject(forKey: fullKey)
            }
        }
        
        public func remove<Value>(
            _ key: Key<Scope, Value>,
        ) {
            let fullKey = key.fullKey(in: namespace)
            userDefaults.removeObject(forKey: fullKey)
        }
        
    }
    
    let userDefaults: UserDefaults
    
    init(userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
    }
    
    package static func open(suiteName: String) -> AppGroupUserDefaults {
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("Unable to open UserDefaults suite: \(suiteName)")
        }
        return AppGroupUserDefaults(userDefaults: defaults)
    }
    
    public static func wrappedKey(forNamespace namespace: Namespace?, key: String) -> String {
        if let namespace {
            return namespace.stringValue + "." + key
        } else {
            return key
        }
    }
    
    package func scoped(to identityNumber: String) -> AccountUserDefaults {
        AccountUserDefaults(base: self, identityNumber: identityNumber)
    }
    
    package func read<Scope, Value>(
        _ key: Key<Scope, Value>,
        namespace: Namespace?,
    ) -> Value {
        let fullKey = key.fullKey(in: namespace)
        return key.decode(userDefaults.object(forKey: fullKey))
    }
    
    package func write<Scope, Value>(
        _ value: Value,
        for key: Key<Scope, Value>,
        namespace: Namespace?,
    ) {
        let fullKey = key.fullKey(in: namespace)
        if let encoded = key.encode(value) {
            userDefaults.set(encoded, forKey: fullKey)
        } else {
            userDefaults.removeObject(forKey: fullKey)
        }
    }
    
    package func remove<Scope, Value>(
        _ key: Key<Scope, Value>,
        namespace: Namespace?,
    ) {
        let fullKey = key.fullKey(in: namespace)
        userDefaults.removeObject(forKey: fullKey)
    }
    
}

private protocol AnyOptional {
    var isNil: Bool { get }
}

extension Optional: AnyOptional {
    var isNil: Bool {
        self == nil
    }
}
