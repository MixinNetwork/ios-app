import Foundation
import MixinClient

extension User {
    
    func matches(lowercasedKeyword keyword: String) -> Bool {
        fullName?.lowercased().contains(keyword) == true
            || identityNumber.contains(keyword)
            || phone?.contains(keyword) == true
    }
    
}
