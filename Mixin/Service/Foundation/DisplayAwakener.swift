import UIKit

final class DisplayAwakener {
    
    typealias Token = UInt
    
    static let shared = DisplayAwakener()
    
    private var nextToken: Token = 0
    private var activeTokens: Set<Token> = []
    
    private init() {
        
    }
    
    func retain() -> Token {
        if Thread.isMainThread {
            let token = nextToken
            activeTokens.insert(token)
            UIApplication.shared.isIdleTimerDisabled = true
            nextToken += 1
            return token
        } else {
            return DispatchQueue.main.sync {
                let token = nextToken
                activeTokens.insert(token)
                UIApplication.shared.isIdleTimerDisabled = true
                nextToken += 1
                return token
            }
        }
    }
    
    func release(token: Token) {
        if Thread.isMainThread {
            activeTokens.remove(token)
            if activeTokens.isEmpty {
                UIApplication.shared.isIdleTimerDisabled = false
            }
        } else {
            DispatchQueue.main.sync {
                activeTokens.remove(token)
                if activeTokens.isEmpty {
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }
        }
    }
    
}
