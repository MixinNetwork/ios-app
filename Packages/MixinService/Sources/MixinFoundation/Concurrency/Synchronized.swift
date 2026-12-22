import Foundation

@propertyWrapper
public final class Synchronized<Value>: @unchecked Sendable {
    
    private let lock = NSLock()
    
    private var _value: Value
    
    public init(value: Value) {
        _value = value
    }
    
    public var wrappedValue: Value {
        get {
            lock.lock()
            let val = _value
            lock.unlock()
            return val
        }
        set {
            lock.lock()
            _value = newValue
            lock.unlock()
        }
    }
    
}
