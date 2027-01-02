import Foundation

extension Web3Reputation {
    
    enum FilterOption: Int, CaseIterable {
        
        case spam
        
        static func options(token: Web3Token) -> Set<Web3Reputation.FilterOption> {
            let options: Set<Web3Reputation.FilterOption>
            if token.level <= Web3Reputation.Level.spam.rawValue {
                options = [.spam]
            } else {
                options = []
            }
            return options
        }
        
    }
    
}
