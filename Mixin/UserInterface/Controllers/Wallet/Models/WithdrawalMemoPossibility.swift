import Foundation
import MixinClient

enum WithdrawalMemoPossibility: String, Sendable {
    
    case positive
    case negative
    case possible
    
    var isRequired: Bool {
        switch self {
        case .positive:
            return true
        case .negative, .possible:
            return false
        }
    }
    
    init?(rawValue: String?) {
        guard let rawValue else {
            return nil
        }
        self.init(rawValue: rawValue)
    }
    
}
