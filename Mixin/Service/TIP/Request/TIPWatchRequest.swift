import Foundation
import MixinFoundation

struct TIPWatchRequest: Encodable, Sendable {
    
    let watcher: String
    let action = "WATCH"
    
    init(watcher: Data) {
        self.watcher = watcher.hexEncodedString()
    }
    
}
