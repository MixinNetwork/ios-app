import Foundation
import MixinClient

struct Deactivation {
    
    let requestedAt: Date
    let effectiveAt: Date
    
    init?(requestedAt: String?, effectiveAt: String?) {
        // A pending deactivation must be reported even if its dates are unreadable
        guard
            let requestedAtDate = requestedAt.map({ Date(rfc3339: $0) ?? Date() }),
            let effectiveAtDate = effectiveAt.map({ Date(rfc3339: $0) ?? Date() })
        else {
            return nil
        }
        self.requestedAt = requestedAtDate
        self.effectiveAt = effectiveAtDate
    }
    
}
