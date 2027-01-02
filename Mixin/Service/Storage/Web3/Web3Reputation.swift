import Foundation

enum Web3Reputation {
    
    enum Level: Int, Sendable {
        case good = 12
        case verified = 11
        case unknown = 10
        case spam = 1
        case scam = 0
    }
    
}
