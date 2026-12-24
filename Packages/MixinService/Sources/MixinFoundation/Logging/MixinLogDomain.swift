import Foundation

public enum MixinLogDomain: Hashable, Sendable {
    
    case general
    case database
    case call
    case conversation(id: String)
    case tip
    case web3
    case route
    case login
    
    public var filename: String {
        switch self {
        case .general:
            return "general.log"
        case .database:
            return "database.log"
        case .call:
            return "call.log"
        case .conversation(let id):
            return "\(id).log"
        case .tip:
            return "tip.log"
        case .web3:
            return "wc.log"
        case .route:
            return "route.log"
        case .login:
            return "login.log"
        }
    }
    
}
