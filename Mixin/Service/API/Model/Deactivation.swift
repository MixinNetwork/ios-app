import Foundation
import MixinClient

struct Deactivation {
    
    let requestedAt: Date
    let effectiveAt: Date
    
    init?(requestedAt: String?, effectiveAt: String?) {
        guard
            let requestedAtDate = requestedAt?.toUTCDate(),
            let effectiveAtDate = effectiveAt?.toUTCDate()
        else {
            return nil
        }
        self.requestedAt = requestedAtDate
        self.effectiveAt = effectiveAtDate
    }
    
}
