import Foundation

public enum MixinLogLevel: Int, Comparable, Sendable {
    
    case debug = 0
    case info = 1
    case warning = 2
    case error = 3
    
    public static func < (lhs: MixinLogLevel, rhs: MixinLogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
    
    var label: String {
        switch self {
        case .debug:
            return "[DEBUG]"
        case .info:
            return "[INFO] "
        case .warning:
            return "[WARN] "
        case .error:
            return "[ERROR]"
        }
    }
    
}
